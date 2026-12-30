#!/usr/bin/env bash
# Provisiona o armazenamento dos arquivos do candidato e dos termos das bancas no MinIO
# (ADR-0146 do uniplus-api, uniplus-infra#682):
#
#   - cria as chaves mestras `uniplus-arquivos-candidato` e
#     `uniplus-documentos-das-bancas` no KES (identidade `provisioner`, a única
#     que cria) e liga o MinIO ao KES por mTLS (identidade
#     `minio`, só generate/decrypt);
#   - cria, para cada um dos dois usos, os buckets de envio (quarentena) e
#     definitivo, todos privados, com SSE-KMS como cifra padrão;
#   - expiração em cada bucket de envio, OBRIGATÓRIA: se a regra não puder ser
#     criada ou conferida, o script falha (sem `|| true`). No envio do candidato, 1 dia;
#     no dos termos, PRAZO_ENVIO_TERMOS_DIAS, ajustando a regra que tiver outro prazo;
#   - CORS do MinIO para a origem do web, expondo o ETag;
#   - políticas e usuários da API e do verificador, conforme a tabela da ADR;
#   - audit webhook, quando AUDIT_WEBHOOK_ENDPOINT é informado.
#
# Ordem: (1) provisionar-verificacao.sh; (2) o ArgoCD sincroniza o KES
# (Application platform-kes saudável); (3) este script, na VM de infraestrutura.
# O MinIO fica nesta VM e o KES no cluster da VM de aplicação: a ligação usa TLS
# com validação do certificado, pelo nome KES_HOST, na porta 7373.
# Idempotente. Reinicia o MinIO só quando a configuração do KES/CORS/audit muda.
#
# Uso: AMBIENTE=prd ./provisionar-arquivos-candidato.sh [--dry-run]
#
# Variáveis (as de lib-comum.sh valem aqui):
#   KES_HOST                nome ou endereço presente no certificado do KES (obrigatório)
#   KES_CA_FILE             certificado do KES ou da autoridade que o assinou (obrigatório)
#   MINIO_TLS_DIR           diretório do certificado do MinIO (default $DATA_BASE/minio/tls)
#   VAULT_URL               ver lib-vault.sh
#   ORIGEM_WEB              origem do web para o CORS (obrigatória em hml)
#   PRAZO_ENVIO_TERMOS_DIAS prazo, em dias, para apagar do bucket de envio o termo que
#                           não foi verificado (obrigatório; cada ambiente informa o seu)
#   AUDIT_WEBHOOK_ENDPOINT  URL do coletor de logs que recebe o audit do MinIO.
#                           Vazio = audit NÃO configurado (o script avisa no fim).
#   AUDIT_WEBHOOK_TOKEN     token de autenticação do coletor (opcional)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib-comum.sh
source "$SCRIPT_DIR/lib-comum.sh"
# shellcheck source=lib-conferencias-minio.sh
source "$SCRIPT_DIR/lib-conferencias-minio.sh"

mostrar_uso() {
    echo "Uso: AMBIENTE=prd $0 [--dry-run]"
    echo "Informe KES_HOST com o nome ou endereço do certificado do KES e KES_CA_FILE com o caminho do certificado de confiança."
    echo "Para certificado próprio, informe o certificado do KES; para certificado do domínio, informe a cadeia de confiança."
}

analisar_argumentos "$@"
exigir_usuario_comum
exigir_infra_fqdn
exigir_variavel INFRA_IP "endereço da VM de dados"
exigir_app_fqdn
exigir_variavel ORIGEM_WEB "origem do web"
KES_HOST="${KES_HOST:-}"
KES_CA_FILE="${KES_CA_FILE:-}"
exigir_variavel KES_HOST "nome ou endereço do KES presente no certificado"
exigir_variavel KES_CA_FILE "caminho do certificado de confiança do KES"
# Sem valor assumido: repetir o roteiro sem o prazo não pode encurtar o do ambiente.
PRAZO_ENVIO_TERMOS_DIAS="${PRAZO_ENVIO_TERMOS_DIAS:-}"
exigir_variavel PRAZO_ENVIO_TERMOS_DIAS "prazo, em dias, dos termos das bancas ainda não verificados"
if ! [[ "$PRAZO_ENVIO_TERMOS_DIAS" =~ ^[1-9][0-9]{0,3}$ ]]; then
    echo "ERRO: PRAZO_ENVIO_TERMOS_DIAS deve ser um número inteiro de dias, de 1 a 9999. Nada foi alterado." >&2
    exit 1
fi
[[ -f "$KES_CA_FILE" && -r "$KES_CA_FILE" ]] || { echo "ERRO: KES_CA_FILE não existe ou não é legível." >&2; exit 1; }
openssl x509 -in "$KES_CA_FILE" -noout >/dev/null 2>&1 || { echo "ERRO: KES_CA_FILE não contém um certificado válido." >&2; exit 1; }
if $DRY_RUN; then
    echo "[DRY-RUN] provisionaria o KES, os buckets e os usuários do MinIO"
    echo "[DRY-RUN] o envio dos termos das bancas apagaria o que passa de $PRAZO_ENVIO_TERMOS_DIAS dias"
    echo "[DRY-RUN] KES_HOST=$KES_HOST KES_CA_FILE=$KES_CA_FILE"
    exit 0
fi

definir_url_do_vault
HOST_IP="$INFRA_IP"
MINIO_HOST="$INFRA_FQDN"
MINIO_SCHEME=https
MINIO_TLS_DIR="${MINIO_TLS_DIR:-$DATA_BASE/minio/tls}"
MINIO_PUBLIC_HOST="$INFRA_FQDN"
export MINIO_TLS_DIR MINIO_PUBLIC_HOST
AUDIT_WEBHOOK_ENDPOINT="${AUDIT_WEBHOOK_ENDPOINT:-}"
AUDIT_WEBHOOK_TOKEN="${AUDIT_WEBHOOK_TOKEN:-}"

KES_IMAGE="${KES_IMAGE:-quay.io/minio/kes:2025-03-12T09-35-18Z}"
MC_IMAGE="quay.io/minio/mc:latest"
KES_PORT=7373
KEY_NAME="uniplus-arquivos-candidato"
KEY_NAME_BANCAS="uniplus-documentos-das-bancas"
BUCKET_ENVIO="uniplus-candidato-envio"
BUCKET_DEFINITIVO="uniplus-candidato-definitivo"
BUCKET_ENVIO_TERMOS="uniplus-banca-termos-envio"
BUCKET_DEFINITIVO_TERMOS="uniplus-banca-termos-definitivo"
KES_ENV_FILE="/etc/uniplus-minio-kes.env"
KES_DIR="/etc/uniplus-minio-kes"
APPLIED_MARKER="$DATA_BASE/minio/.kes-applied.sha256"
POLICY_DIR="$SCRIPT_DIR/minio"

log() { echo "[$(date -u +%H:%M:%S)] $*"; }
falha() { echo "ERRO: $*" >&2; exit 1; }

tmpdir=$(mktemp -d)
chmod 700 "$tmpdir"
cleanup() {
    if declare -F vault_desconectar >/dev/null; then
        vault_desconectar 2>/dev/null || true
    fi
    rm -rf "$tmpdir"
}
trap cleanup EXIT
cp "$KES_CA_FILE" "$tmpdir/kes.crt"

# Confere a conexão antes de acessar o Vault ou alterar o armazenamento: a cadeia e o
# nome do certificado são validados pelo curl, e um erro deles não se resolve esperando.
log "Aguardando o KES em https://$KES_HOST:$KES_PORT"
tentativa=0
while :; do
    codigo=0
    curl --disable -fsS --max-time 5 --cacert "$tmpdir/kes.crt" "https://$KES_HOST:$KES_PORT/v1/ready" >/dev/null || codigo=$?
    [[ "$codigo" -ne 0 ]] || break
    case "$codigo" in
        3|35|51|58|60|77|80|82|83|90|91) falha "endereço inválido ou falha de TLS ou de certificado na conexão com o KES (curl $codigo). Confira KES_HOST e KES_CA_FILE." ;;
    esac
    tentativa=$((tentativa + 1))
    [[ "$tentativa" -lt 60 ]] || falha "KES não respondeu em 5 min (Application platform-kes sincronizada? NetworkPolicy do hostPort?)"
    sleep 5
done

# shellcheck source=lib-vault.sh
source "$SCRIPT_DIR/lib-vault.sh"
command -v docker >/dev/null || falha "docker ausente"
for politica in arquivos-candidato-api arquivos-candidato-verificador termos-banca-api termos-banca-verificador; do
    [[ -f "$POLICY_DIR/$politica.policy.json" ]] || falha "política ausente: $POLICY_DIR/$politica.policy.json"
done
vault_conectar "$tmpdir"

# --- Segredos do Vault (só em memória/tmpdir 0700) ----------------------------
kes_key_minio=$(vault_get plataforma/kes/api-keys minio) || falha "chave de API do MinIO no KES ausente no Vault"
kes_key_provisioner=$(vault_get plataforma/kes/api-keys provisioner) || falha "chave de API do provisioner no KES ausente no Vault"
api_access=$(vault_get uniplus/minio/arquivos-candidato-api access_key) || falha "credencial da API ausente no Vault"
api_secret=$(vault_get uniplus/minio/arquivos-candidato-api secret_key) || falha "credencial da API ausente no Vault"
ver_access=$(vault_get uniplus/minio/arquivos-candidato-verificador access_key) || falha "credencial do verificador ausente no Vault"
ver_secret=$(vault_get uniplus/minio/arquivos-candidato-verificador secret_key) || falha "credencial do verificador ausente no Vault"
termos_access=$(vault_get uniplus/minio/termos-banca-api access_key) || falha "credencial dos termos das bancas ausente no Vault (rodar provisionar-verificacao.sh)"
termos_secret=$(vault_get uniplus/minio/termos-banca-api secret_key) || falha "credencial dos termos das bancas ausente no Vault (rodar provisionar-verificacao.sh)"

# --- Chave mestra -------------------------------------------------------------
# A identidade provisioner é a única autorizada a criar. "Já existe" é o estado
# desejado; qualquer outro erro derruba o script.
kes_cli_env="$tmpdir/kes-cli.env"
{
    echo "KES_API_KEY=$kes_key_provisioner"
    echo "KES_SERVER=https://$KES_HOST:$KES_PORT"
    echo "SSL_CERT_FILE=/ca/kes.crt"
} >"$kes_cli_env"
chmod 600 "$kes_cli_env"
for chave in "$KEY_NAME" "$KEY_NAME_BANCAS"; do
    if saida=$(sudo docker run --rm --network host --env-file "$kes_cli_env" \
        -v "$tmpdir/kes.crt:/ca/kes.crt:ro" "$KES_IMAGE" key create "$chave" 2>&1); then
        log "Chave $chave criada no KES."
    elif grep -qi 'exist' <<<"$saida"; then
        log "Chave $chave já existia no KES."
    else
        if [[ "$chave" == "$KEY_NAME_BANCAS" ]]; then
            falha "não consegui criar a chave $chave no KES: $saida. Inclua uniplus-documentos-das-bancas em kes.outrasChaves do ambiente e sincronize o KES."
        fi
        falha "não consegui criar a chave $chave no KES: $saida"
    fi
done
rm -f "$kes_cli_env"
unset kes_key_provisioner

# --- Configuração do MinIO (KES, CORS, audit) ---------------------------------
sudo install -d -m 755 "$KES_DIR"
sudo install -m 644 "$tmpdir/kes.crt" "$KES_DIR/kes.crt"
{
    echo "MINIO_KMS_KES_ENDPOINT=https://$KES_HOST:$KES_PORT"
    echo "MINIO_KMS_KES_API_KEY=$kes_key_minio"
    echo "MINIO_KMS_KES_KEY_NAME=$KEY_NAME"
    echo "MINIO_KMS_KES_CAPATH=/etc/minio/extra/kes.crt"
    # O MinIO não tem CORS por bucket: a origem permitida é global. O ETag já faz
    # parte dos cabeçalhos expostos por padrão (conferido mais adiante).
    echo "MINIO_API_CORS_ALLOW_ORIGIN=$ORIGEM_WEB"
    if [[ -n "$AUDIT_WEBHOOK_ENDPOINT" ]]; then
        echo "MINIO_AUDIT_WEBHOOK_ENABLE_COLETOR=on"
        echo "MINIO_AUDIT_WEBHOOK_ENDPOINT_COLETOR=$AUDIT_WEBHOOK_ENDPOINT"
        [[ -z "$AUDIT_WEBHOOK_TOKEN" ]] || echo "MINIO_AUDIT_WEBHOOK_AUTH_TOKEN_COLETOR=$AUDIT_WEBHOOK_TOKEN"
    fi
} >"$tmpdir/minio-kes.env"
sudo install -m 600 -o root -g root "$tmpdir/minio-kes.env" "$KES_ENV_FILE"
unset kes_key_minio

# A instalação do MinIO reescreve a unit entregando o ambiente acima ao container.
DATA_HOST_IP="$HOST_IP" "$SCRIPT_DIR/instalar-minio.sh" --skip-buckets
estado=$(sudo sha256sum "$KES_ENV_FILE" "$KES_DIR/kes.crt" /etc/systemd/system/uniplus-minio.service | awk '{print $1}' | sha256sum | awk '{print $1}')
if [[ "$(sudo cat "$APPLIED_MARKER" 2>/dev/null || true)" != "$estado" ]]; then
    log "Configuração do KES/CORS/audit mudou — reiniciando o MinIO"
    sudo systemctl restart uniplus-minio
    tentativa=0
    until curl -sf "$MINIO_SCHEME://$MINIO_HOST:9000/minio/health/live" >/dev/null 2>&1; do
        tentativa=$((tentativa + 1))
        [[ "$tentativa" -lt 18 ]] || falha "MinIO não voltou em 90 s (journalctl -u uniplus-minio)"
        sleep 5
    done
    printf '%s\n' "$estado" | sudo tee "$APPLIED_MARKER" >/dev/null
else
    log "Configuração do MinIO inalterada — sem reinício."
fi

# --- mc ----------------------------------------------------------------------
# Credenciais por --env-file em tmpdir 0700, nunca em argv (visível em `ps`).
root_user=$(sudo grep '^root_user=' "$DATA_BASE/minio/.bootstrap-creds" | cut -d= -f2-)
root_pw=$(sudo grep '^root_pw=' "$DATA_BASE/minio/.bootstrap-creds" | cut -d= -f2-)
[[ -n "$root_user" && -n "$root_pw" ]] || falha "credenciais root do MinIO ausentes em $DATA_BASE/minio/.bootstrap-creds"
mc_env="$tmpdir/mc.env"
{
    echo "MC_HOST_uniplus=${MINIO_SCHEME}://${root_user}:${root_pw}@${MINIO_HOST}:9000"
    echo "API_ACCESS=$api_access"
    echo "API_SECRET=$api_secret"
    echo "VER_ACCESS=$ver_access"
    echo "VER_SECRET=$ver_secret"
    echo "TERMOS_ACCESS=$termos_access"
    echo "TERMOS_SECRET=$termos_secret"
} >"$mc_env"
chmod 600 "$mc_env"
unset root_user root_pw api_secret ver_secret termos_secret

mc() {
    sudo docker run --rm --network host --env-file "$mc_env" -v "$POLICY_DIR:/politicas:ro" "$MC_IMAGE" "$@"
}
# Como `mc`, para o comando que lê a entrada padrão.
mc_com_entrada() {
    sudo docker run -i --rm --network host --env-file "$mc_env" "$MC_IMAGE" "$@"
}
mc_sh() {
    sudo docker run --rm --network host --env-file "$mc_env" -v "$POLICY_DIR:/politicas:ro" \
        --entrypoint /bin/sh "$MC_IMAGE" -c "$1"
}

# --- O MinIO consegue usar a chave? (generate + decrypt) ----------------------
for chave in "$KEY_NAME" "$KEY_NAME_BANCAS"; do
    log "Conferindo a chave $chave no KES pelo MinIO"
    mc admin kms key status uniplus "$chave" || falha "o MinIO não consegue gerar/decifrar com a chave $chave"
done

# --- Buckets e cifra padrão ---------------------------------------------------
for par in "$BUCKET_ENVIO:$KEY_NAME" "$BUCKET_DEFINITIVO:$KEY_NAME" \
    "$BUCKET_ENVIO_TERMOS:$KEY_NAME_BANCAS" "$BUCKET_DEFINITIVO_TERMOS:$KEY_NAME_BANCAS"; do
    bucket="${par%%:*}"
    chave="${par#*:}"
    log "Bucket $bucket (privado, SSE-KMS padrão)"
    mc mb --ignore-existing "uniplus/$bucket"
    conferir_cifra_antes "$bucket" "$chave"
    mc encrypt set sse-kms "$chave" "uniplus/$bucket"
    mc encrypt info "uniplus/$bucket" | grep "$chave" >/dev/null || falha "$bucket sem a cifra padrão $chave"
    conferir_privado "$bucket"
done

for bucket in "$BUCKET_DEFINITIVO" "$BUCKET_DEFINITIVO_TERMOS"; do
    conferir_sem_exclusao_automatica "$bucket"
done

# --- Expiração dos buckets de envio (obrigatória) ------------------------------
verificar_expiracao() {
    mc ilm rule export "uniplus/$1" 2>/dev/null | python3 -c '
import json, sys
texto = sys.stdin.read().strip()
regras = json.loads(texto).get("Rules", []) if texto else []
def cobre_tudo(r):
    filtro = r.get("Filter") or {}
    return not r.get("Prefix") and not filtro.get("Prefix") and "Tag" not in filtro and "And" not in filtro
ok = [r for r in regras if r.get("Status") == "Enabled" and r.get("Expiration", {}).get("Days") == 1 and cobre_tudo(r)]
sys.exit(0 if ok else 1)'
}
if verificar_expiracao "$BUCKET_ENVIO"; then
    log "Expiração de 1 dia já presente em $BUCKET_ENVIO"
else
    log "Criando a regra de expiração de 1 dia em $BUCKET_ENVIO"
    mc ilm rule add --expire-days 1 "uniplus/$BUCKET_ENVIO"
fi
verificar_expiracao "$BUCKET_ENVIO" || falha "$BUCKET_ENVIO sem a regra de expiração de 1 dia — o provisionamento não pode continuar"

# No envio dos termos, uma só regra, com o prazo informado. A importação troca todas as
# regras de uma vez: uma regra antiga, mais curta, continuaria apagando os arquivos.
regra_unica_de_expiracao() {
    mc ilm rule export "uniplus/$1" 2>/dev/null | PRAZO="$2" python3 -c '
import json, os, sys
texto = sys.stdin.read().strip()
regras = json.loads(texto).get("Rules", []) if texto else []
def certa(r):
    filtro = r.get("Filter") or {}
    return (r.get("Status") == "Enabled" and r.get("Expiration") == {"Days": int(os.environ["PRAZO"])}
            and "NoncurrentVersionExpiration" not in r and "DelMarkerExpiration" not in r
            and not r.get("Prefix") and not filtro.get("Prefix") and "Tag" not in filtro and "And" not in filtro)
sys.exit(0 if len(regras) == 1 and certa(regras[0]) else 1)'
}
if regra_unica_de_expiracao "$BUCKET_ENVIO_TERMOS" "$PRAZO_ENVIO_TERMOS_DIAS"; then
    log "Expiração de $PRAZO_ENVIO_TERMOS_DIAS dias já presente em $BUCKET_ENVIO_TERMOS"
else
    log "Ajustando a expiração de $BUCKET_ENVIO_TERMOS para $PRAZO_ENVIO_TERMOS_DIAS dias"
    printf '{"Rules":[{"ID":"expira-envio","Status":"Enabled","Expiration":{"Days":%s}}]}' "$PRAZO_ENVIO_TERMOS_DIAS" |
        mc_com_entrada ilm rule import "uniplus/$BUCKET_ENVIO_TERMOS"
fi
regra_unica_de_expiracao "$BUCKET_ENVIO_TERMOS" "$PRAZO_ENVIO_TERMOS_DIAS" ||
    falha "$BUCKET_ENVIO_TERMOS sem a regra única de expiração de $PRAZO_ENVIO_TERMOS_DIAS dias — o provisionamento não pode continuar"

# --- Políticas e usuários -----------------------------------------------------
mc admin policy create uniplus arquivos-candidato-api /politicas/arquivos-candidato-api.policy.json
mc admin policy create uniplus arquivos-candidato-verificador /politicas/arquivos-candidato-verificador.policy.json
mc admin policy create uniplus termos-banca-api /politicas/termos-banca-api.policy.json
mc admin policy create uniplus termos-banca-verificador /politicas/termos-banca-verificador.policy.json
# `user add` é idempotente (reaplica a senha do Vault); o attach só quando falta.
mc_sh 'mc admin user add uniplus "$API_ACCESS" "$API_SECRET" && mc admin user add uniplus "$VER_ACCESS" "$VER_SECRET" && mc admin user add uniplus "$TERMOS_ACCESS" "$TERMOS_SECRET"'
anexar() {
    tem_politica "$1" "$2" || mc admin policy attach uniplus "$2" --user "$1"
    tem_politica "$1" "$2" || falha "usuário $1 deveria ter a política $2"
}
anexar "$api_access" arquivos-candidato-api
anexar "$ver_access" arquivos-candidato-verificador
# O verificador usa uma só credencial para os dois usos; a API, uma para cada.
anexar "$ver_access" termos-banca-verificador
anexar "$termos_access" termos-banca-api
conferir_politicas "$api_access" arquivos-candidato-api
conferir_politicas "$termos_access" termos-banca-api
conferir_politicas "$ver_access" arquivos-candidato-verificador termos-banca-verificador
log "Usuários do MinIO (conferir: ninguém além dos serviços e do root):"
mc admin user list uniplus

# --- CORS: origem do web e ETag exposto ---------------------------------------
for bucket in "$BUCKET_ENVIO" "$BUCKET_ENVIO_TERMOS"; do
    log "Conferindo o CORS de $bucket"
    cabecalhos=$(curl -sS -D - -o /dev/null -H "Origin: $ORIGEM_WEB" "$MINIO_SCHEME://$MINIO_HOST:9000/$bucket/_cors")
    grep -qi "^access-control-allow-origin: $ORIGEM_WEB" <<<"$cabecalhos" || falha "CORS de $bucket não libera $ORIGEM_WEB"
    grep -qi '^access-control-expose-headers:.*etag' <<<"$cabecalhos" || falha "CORS de $bucket não expõe o ETag"
done

# --- Audit --------------------------------------------------------------------
if [[ -n "$AUDIT_WEBHOOK_ENDPOINT" ]]; then
    log "Audit webhook do MinIO apontado para o coletor informado."
else
    echo "[LACUNA] AUDIT_WEBHOOK_ENDPOINT não informado: o audit do MinIO NÃO está sendo enviado a coletor algum." >&2
    echo "         Informe o endpoint do coletor de logs e rode de novo." >&2
fi

shred -u "$mc_env" 2>/dev/null || rm -f "$mc_env"
log "Armazenamento provisionado: $BUCKET_ENVIO, $BUCKET_DEFINITIVO, $BUCKET_ENVIO_TERMOS e $BUCKET_DEFINITIVO_TERMOS."
