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
PRD_ENDERECOS_IP="$PRD_APP_IP $PRD_INFRA_IP $PRD_AUTOMACAO_IP $PRD_KEYCLOAK_INSTITUCIONAL_IP"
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
    for producao in "$@" $PRD_ENDERECOS_IP; do
        if [ "$valor" = "$(host_de_endereco "$producao")" ]; then
            echo "[ERRO] $nome informado é o valor da produção e não pode ser usado em AMBIENTE=hml." >&2
            exit 2
        fi
    done
)

recusar_host_de_producao() { verificar_host_de_producao "$@" || exit 2; }

# Confere um IPv4 ou CIDR IPv4 sem depender de ferramentas externas.
ipv4_pertence_ao_cidr() (
    endereco=$1
    rede=${2%/*}
    prefixo=32
    case $2 in */*) prefixo=${2#*/} ;; esac
    case $prefixo in ''|*[!0-9]*|???*) return 1 ;; esac
    while [ "${prefixo#0}" != "$prefixo" ] && [ "${#prefixo}" -gt 1 ]; do prefixo=${prefixo#0}; done
    [ "$prefixo" -le 32 ] || return 1
    for ipv4 in "$endereco" "$rede"; do
        case $ipv4 in ''|*[!0-9.]*|.*|*.|*..*) return 1 ;; esac
        IFS=.
        set -f
        set -- $ipv4
        [ "$#" -eq 4 ] || return 1
        numero=0
        for octeto do
            [ "${#octeto}" -le 3 ] || return 1
            while [ "${octeto#0}" != "$octeto" ] && [ "${#octeto}" -gt 1 ]; do octeto=${octeto#0}; done
            [ "$octeto" -le 255 ] || return 1
            numero=$((numero * 256 + octeto))
        done
        if [ "$ipv4" = "$endereco" ]; then valor_endereco=$numero; else valor_rede=$numero; fi
    done
    # Quando a rede e o endereço são iguais, ambos têm o mesmo valor.
    valor_rede=${valor_rede:-$numero}
    deslocamento=$((32 - prefixo))
    [ $((valor_endereco >> deslocamento)) -eq $((valor_rede >> deslocamento)) ]
)

recusar_cidr_de_producao() {
    for endereco_prd in $PRD_ENDERECOS_IP; do
        if ipv4_pertence_ao_cidr "$endereco_prd" "$2"; then
            echo "[ERRO] $1 informado contém endereço da produção e não pode ser usado em AMBIENTE=hml." >&2
            exit 2
        fi
    done
}

# Endereço de máquina: recusa o IP da produção e a rede que o contenha.
recusar_endereco_de_producao() {
    recusar_host_de_producao "$1" "$2"
    recusar_cidr_de_producao "$1" "$2"
}

recusar_valores_de_producao() {
    [ "$AMBIENTE" = hml ] || return 0
    recusar_endereco_de_producao APP_IP "${APP_IP:-}"
    recusar_endereco_de_producao INFRA_IP "${INFRA_IP:-}"
    recusar_endereco_de_producao AUTOMACAO_IP "${AUTOMACAO_IP:-}"
    recusar_endereco_de_producao KEYCLOAK_INSTITUCIONAL_IP "${KEYCLOAK_INSTITUCIONAL_IP:-}"
    recusar_host_de_producao INFRA_FQDN "${INFRA_FQDN:-}" "$PRD_INFRA_FQDN"
    recusar_host_de_producao APP_FQDN "${APP_FQDN:-}" "$PRD_APP_FQDN"
    recusar_host_de_producao NOME_DO_VAULT "${NOME_DO_VAULT:-}" "$PRD_NOME_DO_VAULT"
    recusar_host_de_producao ORIGEM_WEB "${ORIGEM_WEB:-}" "$PRD_ORIGEM_WEB"
    recusar_host_de_producao KES_HOST "${KES_HOST:-}" "$PRD_APP_FQDN"
    recusar_host_de_producao VAULT_URL "${VAULT_URL:-}" "$PRD_NOME_DO_VAULT"
    recusar_endereco_de_producao DATA_HOST_IP "${DATA_HOST_IP:-}"
    recusar_host_de_producao MINIO_PUBLIC_HOST "${MINIO_PUBLIC_HOST:-}" "$PRD_INFRA_FQDN"
    recusar_host_de_producao KAFKA_PUBLIC_HOST "${KAFKA_PUBLIC_HOST:-}" "$PRD_INFRA_FQDN"
    recusar_host_de_producao REDIS_TLS_HOST "${REDIS_TLS_HOST:-}" "$PRD_INFRA_FQDN"
    recusar_cidr_de_producao APP_CIDR "${APP_CIDR:-}"
    recusar_cidr_de_producao ACERVO_PUBLICO_ORIGEM "${ACERVO_PUBLICO_ORIGEM:-}"
    recusar_brokers_de_producao || exit 2
}

# BOOTSTRAP é uma lista de brokers separada por vírgulas.
recusar_brokers_de_producao() (
    brokers=${BOOTSTRAP:-}
    while [ -n "$brokers" ]; do
        broker=${brokers%%,*}
        recusar_host_de_producao BOOTSTRAP "$broker" "$PRD_INFRA_FQDN"
        if [ "$broker" = "$brokers" ]; then
            brokers=
        else
            brokers=${brokers#*,}
        fi
    done
)
recusar_valores_de_producao
