#!/usr/bin/env bash
set -euo pipefail

for comando in helm python3; do
  if ! command -v "$comando" >/dev/null 2>&1; then
    printf 'Dependência ausente: instale %s para executar este teste.\n' "$comando" >&2
    exit 2
  fi
done
if ! python3 -c 'import yaml' >/dev/null 2>&1; then
  printf 'Dependência ausente: instale o módulo Python PyYAML para executar este teste.\n' >&2
  exit 2
fi

cd "$(dirname "$0")/.."
chart=apps/uniplus-api-host
bloco=uniplusApiHost.selecao.avisoDaSessao
campo=$bloco.enderecoDosAgendamentos
base=(--set uniplusApiHost.enabled=true --set uniplusApiHost.networkPolicy.enabled=false
  --set uniplusApiHost.aspnet.environment=Development --set uniplusApiHost.oidc.enabled=false
  --set uniplusApiHost.otel.enabled=false --set uniplusApiHost.database.host=exemplo
  --set uniplusApiHost.redis.host=exemplo --set uniplusApiHost.storage.endpoint=exemplo
  --set uniplusApiHost.email.remetente=nao-responda@exemplo.invalid
  --set uniplusApiHost.migrationJob.enabled=true)
total=0
falhas=0
resultado() {
  local descricao=$1
  shift
  total=$((total + 1))
  if "$@"; then
    printf '%s: ok\n' "$descricao"
  else
    printf '%s: FALHOU\n' "$descricao"
    falhas=$((falhas + 1))
  fi
}
confere() {
  local esperado=$1 saida
  shift
  saida=$(helm template teste "$chart" "${base[@]}" "$@") || return 1
  printf '%s\n' "$saida" | python3 -c '
import sys, yaml
documentos = [d for d in yaml.safe_load_all(sys.stdin) if d and d.get("kind") in ("Deployment", "Job")]
assert {d["kind"] for d in documentos} == {"Deployment", "Job"} and len(documentos) == 2
for documento in documentos:
    variaveis = documento["spec"]["template"]["spec"]["containers"][0]["env"]
    valores = [v["value"] for v in variaveis if v["name"] == "Selecao__AvisoDaSessao__EnderecoDosAgendamentos"]
    assert valores == ([sys.argv[1]] if sys.argv[1] else []), (documento["kind"], valores)
' "$esperado"
}
recusa() {
  local valor=$1 saida
  if saida=$(helm template teste "$chart" "${base[@]}" --set-string "$campo=$valor" 2>&1); then
    return 1
  fi
  [[ $saida == *"$campo"* ]] || return 1
  if [[ $valor == *'@'* ]]; then
    [[ $saida == *'valor omitido'* && $saida != *"$valor"* && $saida != *'senha'* ]]
  else
    [[ $saida == *"$valor"* ]]
  fi
}

resultado 'Valor padrão vazio' confere ''
resultado 'Valor vazio' confere '' --set-string "$campo="
resultado 'Valor nulo' confere '' --set-json "$campo=null"
resultado 'Bloco nulo' confere '' --set-json "$bloco=null"
resultado 'Bloco vazio' confere '' --set-json "$bloco={}"
resultado 'Bloco não é mapa' confere '' --set-string "$bloco=texto"
endereco=https://portal.exemplo.invalid/meus-agendamentos
resultado 'Endereço HTTPS' confere "$endereco" --set-string "$campo=$endereco"
endereco=https://portal.exemplo.invalid:65535/meus-agendamentos
resultado 'Porta válida' confere "$endereco" --set-string "$campo=$endereco"
resultado 'Google Meet recusado' recusa 'https://meet.google.com/agendamentos'
resultado 'Google Meet em maiúsculas recusado' recusa 'https://MEET.GOOGLE.COM/agendamentos'
resultado 'Porta zero recusada' recusa 'https://portal.exemplo.invalid:0/agendamentos'
resultado 'Porta acima do limite recusada' recusa 'https://portal.exemplo.invalid:99999/agendamentos'
resultado 'HTTP recusado' recusa 'http://portal.exemplo.invalid/agendamentos'
resultado 'Parâmetro recusado' recusa 'https://portal.exemplo.invalid/agendamentos?pagina=1'
resultado 'Fragmento recusado' recusa 'https://portal.exemplo.invalid/agendamentos#inicio'
resultado 'Credencial recusada e omitida' recusa 'https://usuario:senha@portal.exemplo.invalid/agendamentos'
resultado 'Endereço relativo recusado' recusa '/meus-agendamentos'
printf 'Total: %s; falhas: %s\n' "$total" "$falhas"
(( falhas == 0 ))
