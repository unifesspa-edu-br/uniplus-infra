#!/usr/bin/env bash

conferir_privado() {
    local saida
    saida=$(mc anonymous get "uniplus/$1" --json 2>&1) || falha "não consegui consultar o acesso anônimo de $1: $saida"
    python3 -c '
import json, sys
try:
    dados = json.load(sys.stdin)
    valido = dados["status"] == "success" and dados["permission"] == "private"
except (ValueError, KeyError, TypeError):
    valido = False
sys.exit(0 if valido else 1)' <<<"$saida" || falha "$1 não tem acesso anônimo privado"
}

conferir_cifra_antes() {
    local saida
    if saida=$(mc encrypt info "uniplus/$1" --json 2>&1); then
        python3 -c '
import json, sys
try:
    dados = json.load(sys.stdin)
    cifra = dados["encryption"]
    valido = dados["status"] == "success" and cifra["algorithm"] == "aws:kms" and cifra["keyId"] == sys.argv[1]
except (ValueError, KeyError, TypeError):
    valido = False
sys.exit(0 if valido else 1)' "$2" <<<"$saida" || falha "$1 tem cifra diferente da esperada: $2"
    elif python3 -c '
import json, sys
try:
    dados = json.load(sys.stdin)
    codigo = dados["error"]["cause"]["error"]["Code"]
    valido = dados["status"] == "error" and codigo == "ServerSideEncryptionConfigurationNotFoundError"
except (ValueError, KeyError, TypeError):
    valido = False
sys.exit(0 if valido else 1)' <<<"$saida"; then
        log "$1 ainda não tem cifra configurada"
    else
        falha "não consegui consultar a cifra de $1: $saida"
    fi
}

conferir_sem_exclusao_automatica() {
    local saida
    if saida=$(mc ilm rule export "uniplus/$1" 2>&1); then
        python3 -c '
import json, sys
try:
    regras = json.load(sys.stdin)["Rules"]
    assert isinstance(regras, list)
    for regra in regras:
        if regra["Status"] == "Enabled":
            expiracao = regra.get("Expiration") or {}
            if (any(campo in expiracao for campo in ("Days", "Date", "ExpiredObjectDeleteMarker"))
                    or "NoncurrentVersionExpiration" in regra or "DelMarkerExpiration" in regra):
                sys.exit(1)
except (ValueError, KeyError, TypeError, AttributeError, AssertionError):
    sys.exit(1)' <<<"$saida" || falha "$1 tem exclusão automática ou configuração de ciclo de vida inválida"
    elif [[ "$saida" == *"The lifecycle configuration does not exist"* ]]; then
        log "$1 não tem ciclo de vida configurado"
    else
        falha "não consegui consultar o ciclo de vida de $1: $saida"
    fi
}

tem_politica() {
    local informacoes resultado
    informacoes=$(mc admin user info uniplus "$1" --json) || falha "não consegui consultar as políticas do usuário $1"
    if python3 -c '
import json, sys
try:
    dados = json.load(sys.stdin)
    politicas = dados.get("policyName", "").split(",")
except (ValueError, AttributeError, TypeError):
    sys.exit(2)
sys.exit(0 if sys.argv[1] in politicas else 1)' "$2" <<<"$informacoes"; then
        return 0
    else
        resultado=$?
        [[ "$resultado" -eq 1 ]] || falha "não consegui ler as políticas do usuário $1"
        return 1
    fi
}

conferir_politicas() {
    local informacoes resultado
    informacoes=$(mc admin user info uniplus "$1" --json) || falha "não consegui consultar as políticas do usuário $1"
    if python3 -c '
import json, sys
try:
    dados = json.load(sys.stdin)
    grupos = dados.get("memberOf", [])
    if not isinstance(grupos, list):
        sys.exit(2)
    if grupos:
        sys.exit(3)
    nomes = dados.get("policyName", "")
    politicas = nomes.split(",") if nomes else []
    valido = len(politicas) == len(sys.argv[1:]) and set(politicas) == set(sys.argv[1:])
except (ValueError, AttributeError, TypeError):
    valido = False
sys.exit(0 if valido else 1)' "${@:2}" <<<"$informacoes"; then
        return 0
    else
        resultado=$?
        [[ "$resultado" -ne 3 ]] || falha "usuário $1 pertence a grupo; a permissão pode vir do grupo"
        falha "usuário $1 tem políticas diferentes das esperadas: ${*:2}"
    fi
}
