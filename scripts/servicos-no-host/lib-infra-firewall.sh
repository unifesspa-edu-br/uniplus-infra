#!/usr/bin/env bash
# Firewall da VM de infraestrutura: só a VM de aplicação alcança as portas dos
# serviços de dados, todas com TLS. A VM de automação alcança só o PostgreSQL, para
# o backup antes da migration; o servidor do Keycloak institucional, também só ele. Carregado com `source` por bootstrap-infra.sh.
# Não mexe no acesso SSH nem liga o firewall: ele já vem ativo da VM.

PORTAS_INFRA=(5432 6379 9000 9092 5671 15671)

step_firewall() {
    log_info "Conferindo as regras do firewall da VM de infraestrutura..."
    local porta
    if ! $DRY_RUN && ! sudo ufw status | grep '^Status: active' >/dev/null; then
        log_warn "ufw inativo: ligue-o, liberando antes o SSH, e rode de novo."
        return 0
    fi
    [[ -n "$APP_IP" ]] || { log_error "Informe APP_IP para configurar o firewall."; return 2; }
    for porta in "${PORTAS_INFRA[@]}"; do
        if $DRY_RUN; then
            echo "[DRY-RUN] firewall: porta $porta liberada para a VM de aplicação"
        else
            run "sudo ufw allow from $APP_IP to any port $porta proto tcp"
        fi
    done
    if [[ -n "$AUTOMACAO_IP" ]]; then
        if $DRY_RUN; then
            echo "[DRY-RUN] firewall: PostgreSQL liberado para a VM de automação"
        else
            run "sudo ufw allow from $AUTOMACAO_IP to any port 5432 proto tcp"
        fi
    elif $DRY_RUN; then
        echo "[DRY-RUN] firewall: sem regra para a VM de automação"
    fi
    if [[ -n "$KEYCLOAK_INSTITUCIONAL_IP" ]]; then
        if $DRY_RUN; then
            echo "[DRY-RUN] firewall: PostgreSQL liberado para o Keycloak institucional"
        else
            run "sudo ufw allow from $KEYCLOAK_INSTITUCIONAL_IP to any port 5432 proto tcp"
        fi
    fi
}
