#!/usr/bin/env bash
# Testa lib-transit.sh com um Vault simulado em arquivos: nenhuma rede, nenhum segredo.
set -euo pipefail
cd "$(dirname "$0")/.."

export AMBIENTE=teste
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
VAULT_BODY_FILE="$TMP/corpo"
mkdir -p "$TMP/keys" "$TMP/acl"
: >"$TMP/chamadas"
echo '{"data":{}}' >"$TMP/mounts"

log_success() { :; }
log_error() { echo "$*" >&2; }

# Responde como o Vault às rotas que lib-transit.sh usa e anota cada escrita.
vault_api() {
    local metodo="$1" rota="$2" corpo="${3:-}" chave="${2##*/}"
    [[ "$metodo" == GET ]] || echo "$metodo $rota" >>"$TMP/chamadas"
    VAULT_HTTP_STATUS=200
    case "$metodo $rota" in
        "GET sys/mounts") cp "$TMP/mounts" "$VAULT_BODY_FILE" ;;
        "POST sys/mounts/"*) sed -i "s#{\"data\":{#&\"$chave/\":{},#; s#,}}#}}#" "$TMP/mounts" ;;
        GET\ *"/keys/"*)
            if [[ -f "$TMP/keys/$chave" ]]; then cp "$TMP/keys/$chave" "$VAULT_BODY_FILE"; else VAULT_HTTP_STATUS=404; fi ;;
        POST\ *"/keys/"*"/config") ;;
        POST\ *"/keys/"*) printf '{"data":%s}' "$corpo" >"$TMP/keys/$chave" ;;
        "PUT sys/policies/acl/"*) CORPO="$corpo" python3 -c 'import json, os; print(json.loads(os.environ["CORPO"])["policy"])' >"$TMP/acl/$chave" ;;
        "POST auth/kubernetes/role/"*) ;;
        *) echo "rota não prevista no teste: $metodo $rota" >&2; exit 1 ;;
    esac
}
exigir_sucesso() { vault_api "$@"; [[ "$VAULT_HTTP_STATUS" == 2* ]]; }

# shellcheck source=servicos-no-host/lib-transit.sh
source scripts/servicos-no-host/lib-transit.sh

falhar() { echo "FALHOU: $*" >&2; exit 1; }
criadas() { grep -E '^POST .*/keys/[^/]+$' "$TMP/chamadas" || true; }

NOVA=uniplus-selecao-confirmacao-hmac
CAMINHO="$MOUNT_UNIPLUS/keys/$NOVA"
POLITICA="$TMP/acl/uniplus-api-host"

configurar_transit
grep -qx "POST $CAMINHO" "$TMP/chamadas" || falhar "Vault novo: a chave $NOVA não foi criada"
cmp -s "$TMP/keys/$NOVA" "$TMP/keys/uniplus-selecao-sensiveis-hmac" || falhar "a chave $NOVA difere das demais chaves HMAC"
grep -qxF "path \"$MOUNT_UNIPLUS/hmac/$NOVA\" { capabilities = [\"update\"] }" "$POLITICA" || falhar "a API não pode calcular o HMAC"
grep -qxF "path \"$MOUNT_UNIPLUS/hmac/$NOVA/*\" { capabilities = [\"update\"] }" "$POLITICA" || falhar "a API não pode escolher o algoritmo do HMAC"
[[ $(grep -c -- "$NOVA" "$POLITICA") == 2 ]] || falhar "a API tem outra permissão sobre $NOVA"

: >"$TMP/chamadas"
configurar_transit
[[ -z "$(criadas)" ]] || falhar "repetir criou chave de novo: $(criadas)"

rm "$TMP/keys/$NOVA"
(cd "$TMP/keys" && sha256sum ./*) >"$TMP/antes"
: >"$TMP/chamadas"
configurar_transit
[[ "$(criadas)" == "POST $CAMINHO" ]] || falhar "Vault em uso: esperada só a chave que falta, veio: $(criadas)"
(cd "$TMP/keys" && sha256sum --quiet -c "$TMP/antes") || falhar "uma chave existente mudou"

echo "Chaves do Transit: certo."
