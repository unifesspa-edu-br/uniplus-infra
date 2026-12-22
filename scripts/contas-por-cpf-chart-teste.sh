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
p=uniplusApiHost.contasPorCpf
base=(--set uniplusApiHost.enabled=true --set uniplusApiHost.networkPolicy.enabled=false
  --set uniplusApiHost.aspnet.environment=Development --set uniplusApiHost.oidc.enabled=false
  --set uniplusApiHost.otel.enabled=false --set uniplusApiHost.database.host=exemplo
  --set uniplusApiHost.redis.host=exemplo --set uniplusApiHost.storage.endpoint=exemplo
  --set uniplusApiHost.migrationJob.enabled=true)
completo=(--set "$p.enabled=true" --set "$p.baseUrl=https://contas.exemplo"
  --set "$p.caminhoDaConsulta=/consulta" --set "$p.tokenEndpoint=https://identidade.exemplo/token"
  --set "$p.clientId=exemplo")
tmp=$(mktemp -d "${PWD}/.contas-teste.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
falhas=0
render() { helm template t "$chart" "${base[@]}" "$@" >"$tmp/saida" 2>"$tmp/erro"; }
recusa() { local mensagem=$1; shift; if render "$@"; then return 1; fi; grep -q -- "$mensagem" "$tmp/erro"; }
resultado() { if "$@"; then printf 'Cenário %s: ok\n' "$numero"; else printf 'Cenário %s: FALHOU\n' "$numero"; falhas=$((falhas + 1)); fi; }
confere() {
  python3 - "$tmp/saida" "$1" <<'PY'
import sys, yaml
with open(sys.argv[1]) as f:
    docs = list(yaml.safe_load_all(f))
workloads = [d for d in docs if d and d.get('kind') in ('Deployment', 'Job')]
assert len(workloads) == 2
expected = {'BaseUrl', 'CaminhoDaConsulta', 'TokenEndpoint', 'ClientId', 'ClientSecret', 'TempoMaximoDeEsperaEmSegundos', 'MargemDeRenovacaoDoTokenEmSegundos'}
for doc in workloads:
    env = doc['spec']['template']['spec']['containers'][0]['env']
    for x in env:
        ref = x.get('valueFrom', {}).get('secretKeyRef')
        if ref:
            assert ref['name'].strip()
    entries = {x['name'].removeprefix('ContasPorCpf__'): x for x in env if x['name'].startswith('ContasPorCpf__')}
    assert set(entries) == expected
    assert entries['ClientSecret']['valueFrom']['secretKeyRef']['name'] == sys.argv[2]
    assert entries['ClientSecret']['valueFrom']['secretKeyRef']['key'] == 'client_secret'
es = [d for d in docs if d and d.get('kind') == 'ExternalSecret' and d['metadata']['name'].endswith('-contas-por-cpf')]
assert len(es) == (0 if sys.argv[2] == 'existente' else 1)
if es:
    assert es[0]['spec']['data'][0]['secretKey'] == 'client_secret'
    assert es[0]['spec']['data'][0]['remoteRef']['property'] == 'client_secret'
PY
}
c1() { render "${completo[@]}" --set "$p.vaultPath=exemplo" && confere t-uniplus-api-host-contas-por-cpf; }
c2() { recusa clientId "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.clientId="; }
c3() { recusa baseUrl "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.baseUrl=http://exemplo"; }
c4() { recusa caminhoDaConsulta "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.caminhoDaConsulta=//x" && recusa caminhoDaConsulta "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.caminhoDaConsulta=/x?a=1"; }
c5() { recusa tempoMaximoDeEsperaEmSegundos "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.tempoMaximoDeEsperaEmSegundos=0" && recusa tempoMaximoDeEsperaEmSegundos "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.tempoMaximoDeEsperaEmSegundos=1.5"; }
c6() { recusa 'enabled é false' --set "$p.baseUrl=https://contas.exemplo"; }
c7() { render "${completo[@]}" --set "$p.existingSecret=existente" && confere existente; }
c8() { recusa 'vaultPath ou existingSecret' "${completo[@]}"; }
c9() { render "${completo[@]}" --set "$p.vaultPath=exemplo" --set-string "$p.existingSecret= " && confere t-uniplus-api-host-contas-por-cpf; }
c10() {
  local campo=margemDeRenovacaoDoTokenEmSegundos
  recusa 'inteiro de 1 a 2147483647' "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.$campo=2147483648" || return 1
  recusa 'inteiro de 1 a 2147483647' "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.$campo=1e10" || return 1
  render "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.$campo=2147483647"
}
c11() { recusa 'não criaria o Secret' "${completo[@]}" --set "$p.vaultPath=exemplo" --set uniplusApiHost.externalSecrets.enabled=false; }
c12() {
  local campo url
  for campo in baseUrl tokenEndpoint; do
    for url in 'https://usuario@' 'https://usuario:x@contas.exemplo'; do
      recusa 'não pode ter usuário nem senha' "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.$campo=$url" || return 1
    done
  done
}
c13() {
  recusa 'inteiro de 1 a 2147483' "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.tempoMaximoDeEsperaEmSegundos=2147484" &&
    render "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.tempoMaximoDeEsperaEmSegundos=2147483" --set "$p.margemDeRenovacaoDoTokenEmSegundos=2147483647"
}
c14() {
  local valor
  for valor in '' '   '; do
    recusa clientSecretKey "${completo[@]}" --set "$p.vaultPath=exemplo" --set-string "$p.clientSecretKey=$valor" || return 1
    recusa vaultProperty "${completo[@]}" --set "$p.vaultPath=exemplo" --set-string "$p.vaultProperty=$valor" || return 1
  done
}
c15() {
  local campo porta
  for campo in baseUrl tokenEndpoint; do
    for porta in 99999 0; do
      recusa "$campo" "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.$campo=https://contas.exemplo:$porta" || return 1
    done
    render "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.$campo=https://contas.exemplo:8443" || return 1
  done
}
c16() {
  local campo host
  for campo in baseUrl tokenEndpoint; do
    for host in -exemplo exemplo..com exemplo_x.com '[::1]' '[zzz]' 256.1.2.3 1.2.3.4.5; do
      recusa "$campo" "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.$campo=https://$host" || return 1
    done
    for host in contas.exemplo a-b.exemplo.br uniplus-oidc-hml.unifesspa.edu.br 0.0.0.0 255.255.255.255; do
      render "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.$campo=https://$host" || return 1
    done
  done
}
c17() {
  local valor
  for valor in '' '   '; do
    recusa vaultProperty "${completo[@]}" --set "$p.vaultPath=exemplo" --set "$p.existingSecret=existente" --set-string "$p.vaultProperty=$valor" || return 1
  done
}
c18() {
  local campo valor longo
  longo=$(printf '%0254d' 0)
  for campo in clientSecretKey vaultProperty; do
    for valor in 'client secret' 'a/b' '.' '..' "$longo"; do
      recusa "$campo" "${completo[@]}" --set "$p.vaultPath=exemplo" --set-string "$p.$campo=$valor" || return 1
    done
    for valor in client_secret chave-1.x; do
      render "${completo[@]}" --set "$p.vaultPath=exemplo" --set-string "$p.$campo=$valor" || return 1
    done
  done
  recusa clientSecretKey "${completo[@]}" --set "$p.existingSecret=existente" --set-string "$p.clientSecretKey=a/b"
}
c19() {
  local valor longo
  longo=$(printf '%0254d' 0)
  for valor in Maiusculas com_sublinhado 'a..b' 'a.-b' "$longo"; do
    recusa existingSecret "${completo[@]}" --set-string "$p.existingSecret=$valor" || return 1
  done
  render "${completo[@]}" --set-string "$p.existingSecret=meu-segredo.v1"
}
for numero in {1..19}; do resultado "c$numero"; done
(( falhas == 0 ))
