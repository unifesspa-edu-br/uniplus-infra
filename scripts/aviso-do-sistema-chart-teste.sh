#!/usr/bin/env bash
# Confere o aviso do sistema no chart da web: o arquivo que as aplicações leem, a troca dos pods e as recusas.
set -euo pipefail
cd "$(dirname "$0")/.."
chart=apps/uniplus-web
tmp=$(mktemp -d "${PWD}/.aviso-teste.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
base=()
for app in portal selecao ingresso configuracao; do
  p=uniplusWeb.apps.$app
  base+=(--set "$p.enabled=true" --set "$p.host=web.exemplo" --set "$p.pathPrefix=/$app"
    --set "$p.runtimeConfig.apiUrl=https://api.exemplo" --set "$p.runtimeConfig.keycloak.url=https://id.exemplo"
    --set "$p.runtimeConfig.oidc.issuerUrl=https://id.exemplo/realms/teste")
done
render() { helm template t "$chart" "${base[@]}" "$@" >"$tmp/saida" 2>"$tmp/erro"; }
aviso() { python3 -c 'import json,sys; print(json.dumps({"uniplusWeb":{"avisoDoSistema":dict(zip(("texto","exibirDe","exibirAte"),sys.argv[1:]))}}))' "$@" >"$tmp/aviso.json"; }
DE=2026-12-27T07:00:00-03:00 ATE=2026-12-28T07:30:00-03:00
falhas=0
certo() { printf 'ok: %s\n' "$1"; }
errado() { printf 'FALHOU: %s\n' "$1"; falhas=$((falhas + 1)); }
recusa() { local nome=$1 mensagem=$2; if render -f "$tmp/aviso.json"; then errado "$nome"; elif grep -q -- "$mensagem" "$tmp/erro"; then certo "$nome"; else errado "$nome: $(tail -1 "$tmp/erro")"; fi; }
# extrai <arquivo>: aplicação, texto exato do runtime-config.json e checksum do Deployment
extrai() {
  python3 - "$tmp/saida" >"$1" <<'PY'
import json, sys, yaml
r = {}
for d in yaml.safe_load_all(open(sys.argv[1])):
    if not d: continue
    n = d['metadata']['name'].removesuffix('-runtime-config')
    if d['kind'] == 'ConfigMap': r.setdefault(n, {})['texto'] = d['data']['runtime-config.json']; json.loads(r[n]['texto'])
    if d['kind'] == 'Deployment': r.setdefault(n, {})['soma'] = d['spec']['template']['metadata']['annotations']['checksum/runtime-config']
assert len(r) == 4, list(r)
json.dump(r, sys.stdout)
PY
}
render; extrai "$tmp/sem"
if grep -q avisoDoSistema "$tmp/sem"; then errado 'sem aviso, o campo não aparece'; else certo 'sem aviso, o campo não aparece'; fi

texto=$'As inscrições serão "suspensas" às 7h.\nSalve <antes> & volte depois \\ até 30 min.'
aviso "$texto" "$DE" "$ATE"; render -f "$tmp/aviso.json"; extrai "$tmp/com"
if python3 - "$tmp/sem" "$tmp/com" "$texto" "$DE" "$ATE" <<'PY'
import json, sys
sem, com = (json.load(open(f)) for f in sys.argv[1:3])
for n in sem:
    a, b = json.loads(sem[n]['texto']), json.loads(com[n]['texto'])
    assert b.pop('avisoDoSistema') == {'texto': sys.argv[3], 'exibirDe': sys.argv[4], 'exibirAte': sys.argv[5]}, n
    assert a == b and sem[n]['soma'] != com[n]['soma'], n
PY
then certo 'aviso igual nas quatro aplicações, com aspas, acentos e quebra de linha, e os pods são trocados'; else errado 'aviso nas quatro aplicações'; fi

render -f "$tmp/aviso.json" --set uniplusWeb.apps.ingresso.recebeAvisoDoSistema=false; extrai "$tmp/parte"
if python3 - "$tmp/sem" "$tmp/parte" <<'PY'
import json, sys
sem, p = (json.load(open(f)) for f in sys.argv[1:3])
fora = [n for n in p if 'avisoDoSistema' not in json.loads(p[n]['texto'])]
assert len(fora) == 1 and 'ingresso' in fora[0] and sem[fora[0]] == p[fora[0]], fora
PY
then certo 'a aplicação que não recebe o aviso fica igual e não troca de pod'; else errado 'aplicação sem o aviso'; fi

aviso 'Texto' '' "$ATE"; recusa 'sem início' exibirDe
aviso 'Texto' "$DE" ''; recusa 'sem fim' exibirAte
aviso '' "$DE" "$ATE"; recusa 'sem texto' 'texto é obrigatório'
aviso '   ' "$DE" "$ATE"; recusa 'texto em branco' 'texto é obrigatório'
aviso 'Texto' "$ATE" "$DE"; recusa 'fim antes do início' 'depois de exibirDe'
aviso 'Texto' "$DE" "$DE"; recusa 'fim igual ao início' 'depois de exibirDe'
aviso 'Texto' 2026-12-27T10:00:00-03:00 2026-12-27T12:00:00Z; recusa 'fim antes do início em fusos diferentes' 'depois de exibirDe'
aviso 'Texto' 2026-12-27T07:00:00 "$ATE"; recusa 'data sem fuso' exibirDe
for fuso in +24:00 -03:60; do aviso 'Texto' "2026-12-27T07:00:00$fuso" "$ATE"; recusa "fuso inexistente $fuso" exibirDe; done
aviso 'Texto' 2026-13-40T07:00:00-03:00 "$ATE"; recusa 'data inexistente' 'não é uma data válida'
aviso "$(printf 'á%.0s' {1..501})" "$DE" "$ATE"; recusa 'texto com 501 caracteres' '500 caracteres'
aviso "$(printf 'á%.0s' {1..500})" "$DE" "$ATE"; if render -f "$tmp/aviso.json"; then certo 'texto com 500 caracteres'; else errado 'texto com 500 caracteres'; fi
printf '{"uniplusWeb":{"avisoDoSistema":{"texto":"T","exibirDe":"%s","exibirAte":"%s","exibeAte":"x"}}}' "$DE" "$ATE" >"$tmp/aviso.json"; recusa 'campo com nome errado' 'exibeAte não existe'
printf '{"uniplusWeb":{"avisoDoSistema":"Texto solto"}}' >"$tmp/aviso.json"; recusa 'aviso só com texto solto' 'texto, exibirDe e exibirAte'
((falhas == 0))
