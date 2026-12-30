#!/usr/bin/env bash
# Confere a validação TLS e a entrega do endereço e certificado do KES até o fim do provisionamento.
set -euo pipefail

cd "$(dirname "$0")/.."
diretorio=$(mktemp -d "$PWD/.teste-kes.XXXXXX")
servidor=''
limpar() {
    if [[ -n "$servidor" ]]; then kill "$servidor" 2>/dev/null || true; wait "$servidor" 2>/dev/null || true; fi
    rm -rf "$diretorio"
}
trap limpar EXIT
mkdir -p "$diretorio/bin" "$diretorio/host/etc/systemd/system" "$diretorio/dados/minio"
cp -a scripts/servicos-no-host "$diretorio/servicos-no-host"
printf 'root_user=admin-teste\nroot_pw=senha-teste\n' >"$diretorio/dados/minio/.bootstrap-creds"
printf 'serviço de teste\n' >"$diretorio/host/etc/systemd/system/uniplus-minio.service"
cat >"$diretorio/servicos-no-host/instalar-minio.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$*" == --skip-buckets && -z "${MINIO_EXTRA_ENV_FILE:-}" && -z "${MINIO_EXTRA_MOUNT_DIR:-}" ]]
grep '^MINIO_KMS_KES_ENDPOINT=' "$HOST_FALSO/etc/uniplus-minio-kes.env" >"$REGISTRO_MINIO"
cp "$HOST_FALSO/etc/uniplus-minio-kes/kes.crt" "$CERTIFICADO_MINIO"
EOF
chmod +x "$diretorio/servicos-no-host/instalar-minio.sh"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=localhost \
    -addext 'subjectAltName=DNS:localhost' -addext 'basicConstraints=critical,CA:FALSE' \
    -keyout "$diretorio/proprio.key" -out "$diretorio/proprio.crt" >/dev/null 2>&1
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=Autoridade \
    -addext 'basicConstraints=critical,CA:TRUE' -keyout "$diretorio/ca.key" -out "$diretorio/ca.crt" >/dev/null 2>&1
openssl req -newkey rsa:2048 -nodes -subj /CN=localhost -keyout "$diretorio/servidor.key" \
    -out "$diretorio/servidor.csr" >/dev/null 2>&1
printf 'subjectAltName=DNS:localhost\nbasicConstraints=critical,CA:FALSE\n' >"$diretorio/extensoes"
openssl x509 -req -in "$diretorio/servidor.csr" -CA "$diretorio/ca.crt" -CAkey "$diretorio/ca.key" \
    -set_serial 1 -days 1 -extfile "$diretorio/extensoes" -out "$diretorio/servidor.crt" >/dev/null 2>&1

cat >"$diretorio/bin/id" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == -u ]]; then echo 1000; else exec /usr/bin/id "$@"; fi
EOF
cat >"$diretorio/bin/sudo" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >>"$REGISTRO_ALTERACOES"
comando=$1
shift
argumentos=()
ignorar=false
for argumento in "$@"; do
    if $ignorar; then ignorar=false; continue; fi
    if [[ "$comando" == install && ( "$argumento" == -o || "$argumento" == -g ) ]]; then
        ignorar=true
        continue
    fi
    if [[ "$argumento" == /etc/* ]]; then argumento="$HOST_FALSO$argumento"; fi
    argumentos+=("$argumento")
done
case "$comando" in
    install|sha256sum|cat|grep|tee|docker|systemctl) exec "$comando" "${argumentos[@]}" ;;
    *) echo "Comando não permitido: $comando" >&2; exit 1 ;;
esac
EOF
cat >"$diretorio/bin/docker" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
argumentos=" $* "
if [[ "$argumentos" == *' key create '* ]]; then
    anterior=''
    for argumento in "$@"; do
        if [[ "$anterior" == --env-file ]]; then
            printf '%s ' "${!#}" >>"$REGISTRO_KES"
            grep '^KES_SERVER=' "$argumento" >>"$REGISTRO_KES"
        fi
        anterior=$argumento
    done
elif [[ "$argumentos" == *' encrypt info '* ]]; then
    if [[ "$argumentos" == *' --json '* ]]; then
        printf '%s\n' '{"status":"error","error":{"cause":{"error":{"Code":"ServerSideEncryptionConfigurationNotFoundError"}}}}'
        exit 1
    fi
    printf '%s\n' uniplus-arquivos-candidato uniplus-documentos-das-bancas
elif [[ "$argumentos" == *' anonymous get '* ]]; then
    printf '%s\n' '{"status":"success","permission":"private"}'
elif [[ "$argumentos" == *' ilm rule export '* ]]; then
    case "$argumentos" in
        *uniplus-candidato-envio*) dias=1 ;;
        *uniplus-banca-termos-envio*) dias=5 ;;
        *) printf '%s\n' '{"Rules":[]}'; exit 0 ;;
    esac
    printf '{"Rules":[{"Status":"Enabled","Expiration":{"Days":%s}}]}\n' "$dias"
elif [[ "$argumentos" == *' admin user info '* ]]; then
    case "$argumentos" in
        *usuario-api*) politica=arquivos-candidato-api ;;
        *usuario-verificador*) politica=arquivos-candidato-verificador,termos-banca-verificador ;;
        *usuario-termos*) politica=termos-banca-api ;;
        *) exit 1 ;;
    esac
    printf '{"policyName":"%s","memberOf":[]}\n' "$politica"
fi
EOF
cat >"$diretorio/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == 'restart uniplus-minio' ]]
EOF
cat >"$diretorio/bin/curl" <<'EOF'
#!/usr/bin/env bash
for argumento in "$@"; do
    if [[ "$argumento" == https://vault.test/* ]]; then
        echo "acesso ao Vault: $argumento" >>"$REGISTRO_ALTERACOES"
        saida=''
        anterior=''
        for item in "$@"; do
            if [[ "$anterior" == -o ]]; then saida=$item; fi
            anterior=$item
        done
        if [[ -n "$saida" ]]; then
            case "$argumento" in
                *arquivos-candidato-api) usuario=usuario-api ;;
                *arquivos-candidato-verificador) usuario=usuario-verificador ;;
                *termos-banca-api) usuario=usuario-termos ;;
                *) usuario=valor ;;
            esac
            printf '{"data":{"data":{"minio":"valor","provisioner":"valor","access_key":"%s","secret_key":"valor"}}}' "$usuario" >"$saida"
            printf 200
        fi
        exit 0
    fi
    if [[ "$argumento" == https://infra.test:9000/* ]]; then
        printf 'access-control-allow-origin: %s\r\naccess-control-expose-headers: ETag\r\n' "$ORIGEM_WEB"
        exit 0
    fi
done
exec /usr/bin/curl "$@"
EOF
chmod +x "$diretorio/bin/"*
export PATH="$diretorio/bin:$PATH" REGISTRO_ALTERACOES="$diretorio/alteracoes"
export HOST_FALSO="$diretorio/host" REGISTRO_KES="$diretorio/chaves" DATA_BASE="$diretorio/dados"
export REGISTRO_MINIO="$diretorio/minio.env" CERTIFICADO_MINIO="$diretorio/minio.crt"
export AMBIENTE=hml INFRA_FQDN=infra.test INFRA_IP=127.0.0.1 APP_FQDN=app.test
export ORIGEM_WEB=https://web.test PRAZO_ENVIO_TERMOS_DIAS=5 VAULT_URL=https://vault.test ROOT_TOKEN=valor
export NO_PROXY='*' no_proxy='*' TMPDIR="$diretorio"
roteiro="$diretorio/servicos-no-host/provisionar-arquivos-candidato.sh"
total=0
falhas=0
verificar() {
    local nome=$1 esperado=$2 texto=$3
    shift 3
    total=$((total + 1))
    rm -f "$REGISTRO_ALTERACOES"
    local codigo=0
    "$@" >"$diretorio/saida" 2>&1 || codigo=$?
    if [[ "$codigo" == "$esperado" ]] && grep -Fq "$texto" "$diretorio/saida" && [[ ! -s "$REGISTRO_ALTERACOES" ]]; then
        printf '%s: ok\n' "$nome"
    else
        printf '%s: FALHOU (código %s)\n' "$nome" "$codigo"
        cat "$diretorio/saida"
        falhas=$((falhas + 1))
    fi
}
verificar_conexao() {
    local nome=$1 certificado=$2
    total=$((total + 1))
    rm -f "$REGISTRO_ALTERACOES" "$REGISTRO_KES" "$REGISTRO_MINIO" "$CERTIFICADO_MINIO" "$DATA_BASE/minio/.kes-applied.sha256"
    local codigo=0
    env KES_HOST=localhost KES_CA_FILE="$certificado" bash "$roteiro" >"$diretorio/saida" 2>&1 || codigo=$?
    if [[ "$codigo" == 0 ]] && grep -q 'Armazenamento provisionado:' "$diretorio/saida" &&
        [[ $(wc -l <"$REGISTRO_KES") == 2 ]] &&
        grep -Fxq 'uniplus-arquivos-candidato KES_SERVER=https://localhost:7373' "$REGISTRO_KES" &&
        grep -Fxq 'uniplus-documentos-das-bancas KES_SERVER=https://localhost:7373' "$REGISTRO_KES" &&
        grep -Fxq 'MINIO_KMS_KES_ENDPOINT=https://localhost:7373' "$REGISTRO_MINIO" &&
        cmp -s "$certificado" "$CERTIFICADO_MINIO"; then
        printf '%s: ok\n' "$nome"
    else
        printf '%s: FALHOU (código %s)\n' "$nome" "$codigo"
        cat "$diretorio/saida"
        falhas=$((falhas + 1))
    fi
}

verificar falta_certificado 2 KES_CA_FILE env -u KES_CA_FILE KES_HOST=localhost bash "$roteiro" --dry-run
verificar falta_endereco 2 KES_HOST env -u KES_HOST KES_CA_FILE="$diretorio/proprio.crt" bash "$roteiro" --dry-run
verificar arquivo_ausente 1 KES_CA_FILE env KES_HOST=localhost KES_CA_FILE="$diretorio/ausente" bash "$roteiro" --dry-run
verificar arquivo_invalido 1 'não contém um certificado' env KES_HOST=localhost KES_CA_FILE="$diretorio/extensoes" bash "$roteiro" --dry-run
verificar ensaio 0 "KES_HOST=localhost KES_CA_FILE=$diretorio/proprio.crt" env KES_HOST=localhost KES_CA_FILE="$diretorio/proprio.crt" bash "$roteiro" --dry-run

iniciar_servidor() {
    openssl s_server -accept 127.0.0.1:7373 -cert "$1" -key "$2" -www >"$diretorio/servidor.log" 2>&1 &
    servidor=$!
    for _ in {1..50}; do
        if grep -q ACCEPT "$diretorio/servidor.log"; then return; fi
        if ! kill -0 "$servidor" 2>/dev/null; then
            if grep -qi 'address already in use' "$diretorio/servidor.log"; then
                echo 'A porta 7373 está ocupada.' >&2
            else
                cat "$diretorio/servidor.log" >&2
            fi
            exit 1
        fi
        sleep 0.1
    done
    echo 'Servidor local não iniciou.' >&2
    exit 1
}
iniciar_servidor "$diretorio/servidor.crt" "$diretorio/servidor.key"
verificar certificado_diferente 1 'falha de TLS ou de certificado' env KES_HOST=localhost KES_CA_FILE="$diretorio/proprio.crt" bash "$roteiro"
verificar endereco_malformado 1 'endereço inválido' env KES_HOST=2001:db8::1 KES_CA_FILE="$diretorio/ca.crt" bash "$roteiro"
verificar endereco_diferente_na_conexao 1 'falha de TLS ou de certificado' env KES_HOST=127.0.0.1 KES_CA_FILE="$diretorio/ca.crt" bash "$roteiro"
verificar_conexao certificado_de_autoridade "$diretorio/ca.crt"
cat "$diretorio/proprio.crt" "$diretorio/ca.crt" >"$diretorio/cadeia.crt"
verificar_conexao cadeia_com_varios_certificados "$diretorio/cadeia.crt"
kill "$servidor"
wait "$servidor" 2>/dev/null || true
iniciar_servidor "$diretorio/proprio.crt" "$diretorio/proprio.key"
verificar endereco_ausente_no_certificado 1 'falha de TLS ou de certificado' env KES_HOST=127.0.0.1 KES_CA_FILE="$diretorio/proprio.crt" bash "$roteiro"
verificar_conexao certificado_proprio "$diretorio/proprio.crt"

printf 'Total: %s casos; falhas: %s\n' "$total" "$falhas"
(( falhas == 0 ))
