#!/bin/sh
# Validação compartilhada pelos scripts do host e pelos roteiros do Kafka.
validar_ambiente() {
    case "${AMBIENTE:-}" in
        prd|hml) ;;
        '') echo "[ERRO] Informe AMBIENTE=prd ou AMBIENTE=hml antes do comando. Sem ambiente, nenhum script age." >&2; exit 2 ;;
        *) echo "[ERRO] AMBIENTE inválido. Informe AMBIENTE=prd ou AMBIENTE=hml antes do comando." >&2; exit 2 ;;
    esac
}
validar_ambiente

# Valores de produção também servem para recusar sua indicação em homologação.
PRD_APP_IP=200.139.48.121
PRD_INFRA_IP=200.139.48.122
PRD_AUTOMACAO_IP=200.139.48.114
PRD_KEYCLOAK_INSTITUCIONAL_IP=200.139.48.23
PRD_INFRA_FQDN=uniplus-prod-infra.unifesspa.edu.br
PRD_APP_FQDN=uniplus-prod-app.unifesspa.edu.br
PRD_NOME_DO_VAULT=uniplus-vault.unifesspa.edu.br
PRD_ORIGEM_WEB=https://uniplus.unifesspa.edu.br

# Compara nomes sem distinguir maiúsculas ou o ponto final absoluto.
host_de_endereco() (
    host=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
    host=${host#*://}
    host=${host%%/*}
    host=${host##*@}
    host=${host%%:*}
    printf '%s' "${host%.}"
)

verificar_host_de_producao() (
    nome=$1
    valor=$(host_de_endereco "$2")
    shift 2
    [ -n "$valor" ] || return 0
    for producao do
        if [ "$valor" = "$(host_de_endereco "$producao")" ]; then
            echo "[ERRO] $nome informado é o valor da produção e não pode ser usado em AMBIENTE=hml." >&2
            exit 2
        fi
    done
)

recusar_host_de_producao() { verificar_host_de_producao "$@" || exit 2; }

recusar_valores_de_producao() {
    [ "$AMBIENTE" = hml ] || return 0
    recusar_host_de_producao APP_IP "${APP_IP:-}" "$PRD_APP_IP"
    recusar_host_de_producao INFRA_IP "${INFRA_IP:-}" "$PRD_INFRA_IP"
    recusar_host_de_producao AUTOMACAO_IP "${AUTOMACAO_IP:-}" "$PRD_AUTOMACAO_IP"
    recusar_host_de_producao KEYCLOAK_INSTITUCIONAL_IP "${KEYCLOAK_INSTITUCIONAL_IP:-}" "$PRD_KEYCLOAK_INSTITUCIONAL_IP"
    recusar_host_de_producao INFRA_FQDN "${INFRA_FQDN:-}" "$PRD_INFRA_FQDN" "$PRD_INFRA_IP"
    recusar_host_de_producao APP_FQDN "${APP_FQDN:-}" "$PRD_APP_FQDN" "$PRD_APP_IP"
    recusar_host_de_producao NOME_DO_VAULT "${NOME_DO_VAULT:-}" "$PRD_NOME_DO_VAULT" "$PRD_APP_IP" "$PRD_INFRA_IP"
    recusar_host_de_producao ORIGEM_WEB "${ORIGEM_WEB:-}" "$PRD_ORIGEM_WEB"
    recusar_host_de_producao KES_HOST "${KES_HOST:-}" "$PRD_APP_FQDN" "$PRD_APP_IP"
    recusar_host_de_producao VAULT_URL "${VAULT_URL:-}" "$PRD_NOME_DO_VAULT" "$PRD_APP_IP" "$PRD_INFRA_IP"
    recusar_host_de_producao DATA_HOST_IP "${DATA_HOST_IP:-}" "$PRD_INFRA_IP"
    recusar_host_de_producao MINIO_PUBLIC_HOST "${MINIO_PUBLIC_HOST:-}" "$PRD_INFRA_FQDN" "$PRD_INFRA_IP"
    recusar_host_de_producao KAFKA_PUBLIC_HOST "${KAFKA_PUBLIC_HOST:-}" "$PRD_INFRA_FQDN" "$PRD_INFRA_IP"
    recusar_host_de_producao REDIS_TLS_HOST "${REDIS_TLS_HOST:-}" "$PRD_INFRA_FQDN" "$PRD_INFRA_IP"
    case "${APP_CIDR:-}" in
        "$PRD_APP_IP"|"$PRD_APP_IP/32")
            echo "[ERRO] APP_CIDR informado é o valor da produção e não pode ser usado em AMBIENTE=hml." >&2
            exit 2 ;;
    esac
    recusar_brokers_de_producao || exit 2
}

# BOOTSTRAP é uma lista de brokers separada por vírgulas.
recusar_brokers_de_producao() (
    brokers=${BOOTSTRAP:-}
    while [ -n "$brokers" ]; do
        broker=${brokers%%,*}
        recusar_host_de_producao BOOTSTRAP "$broker" "$PRD_INFRA_FQDN" "$PRD_INFRA_IP"
        if [ "$broker" = "$brokers" ]; then
            brokers=
        else
            brokers=${brokers#*,}
        fi
    done
)
recusar_valores_de_producao
