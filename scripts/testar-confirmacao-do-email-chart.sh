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
campo=uniplusApiHost.selecao.confirmacaoDoEmailDaBanca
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
    valores = [v["value"] for v in variaveis if v["name"] == "Selecao__ConfirmacaoDoEmailDaBanca__PedidoDeConfirmacao"]
    assert valores == [sys.argv[1]], (documento["kind"], valores)
' "$esperado"
}
recusa() {
  local mensagem=$1 saida
  shift
  if saida=$(helm template teste "$chart" "${base[@]}" "$@" 2>&1); then
    return 1
  fi
  [[ $saida == *"$mensagem"* ]]
}
recusa_valor() {
  local valor=$1 tipo=${2:---set-string} saida
  if saida=$(helm template teste "$chart" "${base[@]}" "$tipo" "$campo.pedidoDeConfirmacao=$valor" 2>&1); then
    return 1
  fi
  [[ $saida == *"$campo.pedidoDeConfirmacao"* && $saida == *"INDISPONIVEL, OPCIONAL ou OBRIGATORIO"* && $saida == *"recebido: $valor"* ]]
}

resultado 'Valor padrão' confere INDISPONIVEL
resultado 'Confirmação nula ou ausente' confere INDISPONIVEL --set-json "$campo=null"
resultado 'Confirmação vazia' confere INDISPONIVEL --set-json "$campo={}"
resultado 'Pedido nulo ou ausente' confere INDISPONIVEL --set-json "$campo.pedidoDeConfirmacao=null"
resultado 'Pedido vazio' confere INDISPONIVEL --set-string "$campo.pedidoDeConfirmacao="
for valor in INDISPONIVEL OPCIONAL OBRIGATORIO; do
  resultado "Valor $valor" confere "$valor" --set uniplusApiHost.email.enabled=true --set-string "$campo.pedidoDeConfirmacao=$valor"
done
for valor in DESCONHECIDO opcional; do
  resultado "Valor recusado $valor" recusa_valor "$valor"
done
resultado 'Valor falso recusado' recusa_valor false --set-json
resultado 'Valor zero recusado' recusa_valor 0 --set-json
for valor in OPCIONAL OBRIGATORIO; do
  resultado "$valor sem e-mail" recusa "$valor exige uniplusApiHost.email.enabled como true" --set uniplusApiHost.email.enabled=false --set-string "$campo.pedidoDeConfirmacao=$valor"
done
resultado 'Seleção ausente exige limite' recusa 'limiteDeConsultasDeConta.quantidade e .duracao são obrigatórios' --set-json uniplusApiHost.selecao=null
printf 'Total: %s; falhas: %s\n' "$total" "$falhas"
(( falhas == 0 ))
