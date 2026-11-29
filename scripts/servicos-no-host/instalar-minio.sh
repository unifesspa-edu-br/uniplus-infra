#!/usr/bin/env bash
# Instala o MinIO como container Docker gerenciado por systemd, single-node
# single-drive (SNSD). Sem erasure coding (exige 4 drives ou mais): não há
# proteção contra corrupção do drive, e o backup externo é responsabilidade de
# quem opera.
#
# Uso:
#   AMBIENTE=prd ./instalar-minio.sh [--dry-run] [--skip-buckets]
#
# Variáveis de ambiente:
#   DATA_HOST_IP   IPv4 privado a bindar (default: auto-detectado via `hostname -I`)
#   DATA_BASE      Diretório base dos volumes de dados (default: /var/lib/uniplus)
#   ACERVO_PUBLICO_ORIGEM
#                  CIDR de onde o Traefik alcança o MinIO (a origem efetiva das
#                  conexões ao acervo, normalmente APP_CIDR). Entra no modelo
#                  minio/acervo-publico.policy.json.modelo.
#   ACERVO_PUBLICO_POLICY_FILE
#                  Política anônima do bucket do acervo público já pronta. Se
#                  informada, vale como está e ACERVO_PUBLICO_ORIGEM é dispensada.
#                  Sem ela, a política é gerada do modelo versionado.
#
#   MINIO_EXTRA_ENV_FILE
#                  Arquivo de ambiente adicional entregue ao container (docker
#                  --env-file; root:root 0600). Usado para o KES (SSE-KMS), o CORS
#                  e o audit webhook. Default: /etc/uniplus-minio-kes.env, se
#                  existir (escrito por provisionar-arquivos-candidato.sh).
#   MINIO_EXTRA_MOUNT_DIR
#                  Diretório do host montado somente leitura em /etc/minio/extra
#                  (certificado do KES). Default: /etc/uniplus-minio-kes.
#
#   MINIO_TLS_DIR  Diretório com public.crt e private.key legíveis pelo uid 1000.
#                  Preenchido, o MinIO serve HTTPS (--certs-dir) e a verificação
#                  de saúde e o mc passam a usar https://$MINIO_PUBLIC_HOST:9000,
#                  validando o certificado. Vazio (default): HTTP.
#   MINIO_PUBLIC_HOST
#                  Nome no certificado (obrigatório com MINIO_TLS_DIR).
#
# Pré-requisitos: Docker instalado, usuário com sudo sem senha (ou rodar via sudo).
set -euo pipefail

# shellcheck source=lib-ambiente.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib-ambiente.sh"

DRY_RUN=false
SKIP_BUCKETS=false
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=true ;;
        --skip-buckets) SKIP_BUCKETS=true ;;
        -h|--help)
            echo "Uso: AMBIENTE=prd $0 [--dry-run] [--skip-buckets]"
            exit 0
            ;;
        *) echo "Opção inválida: $arg" >&2; exit 2 ;;
    esac
done

if [[ -z "${DATA_HOST_IP:-}" ]] && command -v hostname &>/dev/null; then
    DATA_HOST_IP=$(hostname -I 2>/dev/null | tr ' ' '\n' \
        | grep -E '^(10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.)' \
        | head -1)
fi
if [[ -z "${DATA_HOST_IP:-}" ]]; then
    echo "ERRO: não consegui auto-detectar DATA_HOST_IP. Defina explicitamente: AMBIENTE=$AMBIENTE DATA_HOST_IP=ENDERECO_DA_VM $0" >&2
    exit 1
fi
recusar_valores_de_producao


DATA_BASE="${DATA_BASE:-/var/lib/uniplus}"
CREDS_FILE="$DATA_BASE/minio/.bootstrap-creds"
ENV_FILE="/etc/uniplus-minio.env"
UNIT_FILE="/etc/systemd/system/uniplus-minio.service"
MINIO_IMAGE="quay.io/minio/minio:RELEASE.2025-09-07T16-13-09Z"
MC_IMAGE="quay.io/minio/mc:latest"
MINIO_EXTRA_ENV_FILE="${MINIO_EXTRA_ENV_FILE:-}"
MINIO_EXTRA_MOUNT_DIR="${MINIO_EXTRA_MOUNT_DIR:-}"
if [[ -z "$MINIO_EXTRA_ENV_FILE" ]] && sudo test -f /etc/uniplus-minio-kes.env; then
    MINIO_EXTRA_ENV_FILE=/etc/uniplus-minio-kes.env
    MINIO_EXTRA_MOUNT_DIR=/etc/uniplus-minio-kes
fi
MINIO_TLS_DIR="${MINIO_TLS_DIR:-}"
MINIO_PUBLIC_HOST="${MINIO_PUBLIC_HOST:-}"

minio_scheme="http"
minio_host="$DATA_HOST_IP"
minio_certs_args=""
if [[ -n "$MINIO_TLS_DIR" ]]; then
    if [[ -z "$MINIO_PUBLIC_HOST" ]]; then
        echo "ERRO: MINIO_TLS_DIR exige MINIO_PUBLIC_HOST (nome no certificado)." >&2
        exit 1
    fi
    minio_scheme="https"
    minio_host="$MINIO_PUBLIC_HOST"
    minio_certs_args="--certs-dir /certs"
fi

# Trechos opcionais do `docker run` da unit. Ficam vazios sem as variáveis acima.
extra_run_args=""
if [[ -n "$MINIO_EXTRA_ENV_FILE" ]]; then
    extra_run_args+="  --env-file $MINIO_EXTRA_ENV_FILE \\
"
fi
if [[ -n "$MINIO_TLS_DIR" ]]; then
    extra_run_args+="  -v $MINIO_TLS_DIR:/certs:ro \\
"
fi
if [[ -n "$MINIO_EXTRA_MOUNT_DIR" ]]; then
    extra_run_args+="  -v $MINIO_EXTRA_MOUNT_DIR:/etc/minio/extra:ro \\
"
fi

# Acervo público (ADR-0132 do uniplus-api): bucket dedicado ao documento de ato
# publicado, com leitura anônima de objeto e nada além. A aplicação nunca o cria
# nem lhe aplica política — é este script que o provisiona.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACERVO_PUBLICO_BUCKET="uniplus-acervo-publico"
ACERVO_PUBLICO_POLICY_FILE="${ACERVO_PUBLICO_POLICY_FILE:-}"
ACERVO_PUBLICO_ORIGEM="${ACERVO_PUBLICO_ORIGEM:-}"
mc_env_file=""
politica_gerada=""

# Remove o que o script deixa no host: o arquivo de credenciais do mc (root:root
# 0600, mesmo quando um comando mc falha e o `set -e` encerra o script) e a política
# gerada do modelo.
limpar_temporarios() {
    [[ -z "$politica_gerada" ]] || rm -f "$politica_gerada"
    [[ -z "$mc_env_file" ]] || sudo shred -u "$mc_env_file" 2>/dev/null || sudo rm -f "$mc_env_file"
}
trap limpar_temporarios EXIT

# Gera a política do acervo a partir do modelo versionado, com a origem informada.
gerar_politica_do_acervo() {
    [[ "$ACERVO_PUBLICO_ORIGEM" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}$ ]] || {
        log_error "Informe ACERVO_PUBLICO_ORIGEM (CIDR IPv4, ex.: 10.0.0.5/32) ou ACERVO_PUBLICO_POLICY_FILE."
        exit 1
    }
    politica_gerada=$(mktemp)
    chmod 644 "$politica_gerada"
    sed "s|__ORIGEM__|$ACERVO_PUBLICO_ORIGEM|" "$SCRIPT_DIR/minio/acervo-publico.policy.json.modelo" >"$politica_gerada"
    ACERVO_PUBLICO_POLICY_FILE="$politica_gerada"
}

log_info()    { echo "[INFO] $*"; }
log_success() { echo "[ OK ] $*"; }
log_warn()    { echo "[WARN] $*" >&2; }
log_error()   { echo "[ERROR] $*" >&2; }

run() {
    if $DRY_RUN; then
        echo "[DRY-RUN] $*"
    else
        bash -c "$*"
    fi
}

log_info "DATA_HOST_IP=$DATA_HOST_IP DATA_BASE=$DATA_BASE DRY_RUN=$DRY_RUN"

# A política do acervo é conferida antes de qualquer mudança no host: um arquivo
# ausente, ou que conceda mais que leitura de objeto, aborta aqui — e não depois
# de o bucket já existir sem política ou com uma política larga demais.
if ! $SKIP_BUCKETS; then
    [[ -n "$ACERVO_PUBLICO_POLICY_FILE" ]] || gerar_politica_do_acervo
    if [[ ! -f "$ACERVO_PUBLICO_POLICY_FILE" ]]; then
        log_error "Política do acervo público não encontrada: $ACERVO_PUBLICO_POLICY_FILE"
        exit 1
    fi
    # Só s3:GetObject é admitido. Listagem exporia as chaves do acervo, e escrita
    # ou remoção abririam uma entrada que não seja a publicação do ato. Por isso a
    # política vem sempre de arquivo versionado, aplicada com `set-json` — nunca
    # `mc anonymous set download`, que também libera a listagem do bucket.
    if grep -Eq '"s3:(\*|List[A-Za-z]*|Put[A-Za-z]*|Delete[A-Za-z]*|Abort[A-Za-z]*)"' "$ACERVO_PUBLICO_POLICY_FILE" \
        || ! grep -q '"s3:GetObject"' "$ACERVO_PUBLICO_POLICY_FILE" \
        || ! grep -qF "\"arn:aws:s3:::$ACERVO_PUBLICO_BUCKET/*\"" "$ACERVO_PUBLICO_POLICY_FILE"; then
        log_error "Política do acervo público recusada: $ACERVO_PUBLICO_POLICY_FILE"
        log_error "Ela deve conceder apenas s3:GetObject em arn:aws:s3:::$ACERVO_PUBLICO_BUCKET/*."
        exit 1
    fi
    log_info "Política do acervo público: $ACERVO_PUBLICO_POLICY_FILE"
fi

# Data dir 1000:1000 (uid/gid do usuário dinâmico criado pelo entrypoint da
# imagem — MINIO_UID/MINIO_GID abaixo). Pré-chown evita "Permission denied"
# na primeira escrita de .minio.sys/.
run "sudo mkdir -p $DATA_BASE/minio/data"
run "sudo chown 1000:1000 $DATA_BASE/minio/data"
run "sudo chmod 750 $DATA_BASE/minio/data"

already_initialized=false
if ! $DRY_RUN && sudo test -d "$DATA_BASE/minio/data/.minio.sys" 2>/dev/null; then
    already_initialized=true
fi

# ---- Decisão: .bootstrap-creds (preservar / gerar / abortar) ----
# root_user/root_pw NUNCA admin/minioadmin — gerados via openssl rand.
if $DRY_RUN; then
    log_warn "Dry-run: credenciais MinIO seriam geradas/preservadas em $CREDS_FILE"
elif sudo test -f "$CREDS_FILE" 2>/dev/null; then
    log_success "Bootstrap creds MinIO já existentes — preservando credenciais."
elif $already_initialized; then
    log_error "$CREDS_FILE ausente, mas MinIO já foi formatado em $DATA_BASE/minio/data."
    log_error "Regenerar credenciais agora produziria mismatch com o storage já formatado."
    exit 1
else
    log_info "Gerando credenciais MinIO..."
    root_user=$(openssl rand -hex 16)
    root_pw=$(openssl rand -hex 32)
    sudo tee "$CREDS_FILE" >/dev/null <<EOF
root_user=$root_user
root_pw=$root_pw
EOF
    sudo chown root:root "$CREDS_FILE"
    sudo chmod 600 "$CREDS_FILE"
    log_warn "Credenciais geradas em $CREDS_FILE. Custódia obrigatória antes de descartar."
fi

# EnvironmentFile: nunca passar credenciais inline no ExecStart (evita
# exposição via /proc/<pid>/cmdline). Docker recebe via `-e VAR` (bare),
# systemd resolve o valor do EnvironmentFile no processo docker (client),
# não no daemon.
if $DRY_RUN; then
    log_warn "Dry-run: EnvironmentFile seria escrito em $ENV_FILE"
elif sudo test -f "$CREDS_FILE" 2>/dev/null; then
    root_user=$(sudo grep '^root_user=' "$CREDS_FILE" | cut -d= -f2)
    root_pw=$(sudo grep '^root_pw=' "$CREDS_FILE" | cut -d= -f2)
    if [[ -z "$root_user" || -z "$root_pw" ]]; then
        log_error "root_user/root_pw vazios em $CREDS_FILE — não posso (re)gerar $ENV_FILE."
        exit 1
    fi
    sudo tee "$ENV_FILE" >/dev/null <<EOF
MINIO_ROOT_USER=$root_user
MINIO_ROOT_PASSWORD=$root_pw
MINIO_USERNAME=minio
MINIO_GROUPNAME=minio
MINIO_UID=1000
MINIO_GID=1000
EOF
    sudo chown root:root "$ENV_FILE"
    sudo chmod 600 "$ENV_FILE"
    unset root_user root_pw
fi

# systemd unit: sempre re-aplicado (cheap, corrige drift). Console (9001)
# não é exposto externamente — sem IngressRoute/publicação; acesso só via
# kubectl port-forward ou SSH tunnel.
if $DRY_RUN; then
    log_warn "Dry-run: unit systemd seria escrito em $UNIT_FILE"
else
    sudo tee "$UNIT_FILE" >/dev/null <<UNIT
[Unit]
Description=Uni+ MinIO (SNSD)
After=docker.service network-online.target
Requires=docker.service
Wants=network-online.target

[Service]
Type=simple
Restart=always
RestartSec=10
TimeoutStartSec=120
EnvironmentFile=$ENV_FILE

ExecStartPre=-/usr/bin/docker rm -f uniplus-minio
ExecStart=/usr/bin/docker run --rm --name uniplus-minio \\
  --network host \\
  -e MINIO_ROOT_USER -e MINIO_ROOT_PASSWORD \\
  -e MINIO_USERNAME -e MINIO_GROUPNAME -e MINIO_UID -e MINIO_GID \\
${extra_run_args}  -v $DATA_BASE/minio/data:/data \\
  $MINIO_IMAGE \\
  server $minio_certs_args --address $DATA_HOST_IP:9000 --console-address $DATA_HOST_IP:9001 /data

ExecStop=/usr/bin/docker stop -t 30 uniplus-minio

[Install]
WantedBy=multi-user.target
UNIT
fi

run "sudo systemctl daemon-reload"
run "sudo systemctl enable uniplus-minio"

if $DRY_RUN; then
    log_warn "Dry-run: systemctl start uniplus-minio + smoke test /minio/health/live"
elif sudo systemctl is-active --quiet uniplus-minio; then
    log_success "uniplus-minio já ativo — preservando state (sem restart)."
else
    sudo systemctl start uniplus-minio
    log_info "Aguardando MinIO aceitar conexões..."
    attempts=0
    until curl -sf "$minio_scheme://$minio_host:9000/minio/health/live" >/dev/null 2>&1; do
        attempts=$(( attempts + 1 ))
        if (( attempts >= 18 )); then
            log_error "MinIO não respondeu em 90s. Ver: sudo journalctl -u uniplus-minio -n 50"
            exit 1
        fi
        sleep 5
    done
    log_success "uniplus-minio ativo + /minio/health/live OK."
fi

# ---- Buckets baseline + acervo público (idempotente) ----
if $SKIP_BUCKETS; then
    log_warn "Pulando criação de buckets (--skip-buckets)."
elif $DRY_RUN; then
    log_warn "Dry-run: buckets baseline e $ACERVO_PUBLICO_BUCKET seriam criados via mc mb --ignore-existing"
    log_warn "Dry-run: política anônima de $ACERVO_PUBLICO_BUCKET seria aplicada via mc anonymous set-json $ACERVO_PUBLICO_POLICY_FILE"
else
    root_user=$(sudo grep '^root_user=' "$CREDS_FILE" | cut -d= -f2)
    root_pw=$(sudo grep '^root_pw=' "$CREDS_FILE" | cut -d= -f2)
    log_info "Criando buckets baseline e o acervo público..."
    # Credenciais nunca em argv (visível via `ps`/`/proc/<pid>/cmdline` para
    # qualquer usuário do host) — passadas via --env-file num arquivo
    # temporário root:root 0600, removido logo após o uso.
    mc_env_file=$(sudo mktemp /tmp/uniplus-mc-env.XXXXXX)
    sudo bash -c "cat > '$mc_env_file'" <<EOF
MC_HOST_uniplus=${minio_scheme}://${root_user}:${root_pw}@${minio_host}:9000
EOF
    sudo chown root:root "$mc_env_file"
    sudo chmod 600 "$mc_env_file"
    unset root_user root_pw
    sudo docker run --rm --network host \
        --env-file "$mc_env_file" \
        "$MC_IMAGE" \
        mb --ignore-existing \
        uniplus/keycloak-backups \
        uniplus/loki-chunks \
        uniplus/tempo-traces \
        uniplus/app-uploads \
        uniplus/uniplus-storage \
        "uniplus/$ACERVO_PUBLICO_BUCKET"
    # set-json substitui a política anônima inteira a cada execução: reaplicar é
    # o que faz o arquivo versionado voltar a valer depois de um ajuste manual.
    sudo docker run --rm --network host \
        --env-file "$mc_env_file" \
        -v "$ACERVO_PUBLICO_POLICY_FILE:/politicas/acervo-publico.policy.json:ro" \
        "$MC_IMAGE" \
        anonymous set-json /politicas/acervo-publico.policy.json "uniplus/$ACERVO_PUBLICO_BUCKET"
    log_info "Política anônima em vigor em $ACERVO_PUBLICO_BUCKET:"
    sudo docker run --rm --network host \
        --env-file "$mc_env_file" \
        "$MC_IMAGE" \
        anonymous get-json "uniplus/$ACERVO_PUBLICO_BUCKET"
    sudo shred -u "$mc_env_file" 2>/dev/null || sudo rm -f "$mc_env_file"
    mc_env_file=""
    log_success "Buckets baseline prontos (keycloak-backups, loki-chunks, tempo-traces, app-uploads, uniplus-storage)."
    log_success "Acervo público pronto ($ACERVO_PUBLICO_BUCKET, leitura anônima só de objeto)."
fi
