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
tmp=$(mktemp -d "${PWD}/.termos-teste.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
base=(--set uniplusApiHost.enabled=true --set uniplusApiHost.networkPolicy.enabled=false
  --set uniplusApiHost.aspnet.environment=Development --set uniplusApiHost.oidc.enabled=false
  --set uniplusApiHost.otel.enabled=false --set uniplusApiHost.database.host=exemplo
  --set uniplusApiHost.redis.host=exemplo --set uniplusApiHost.storage.endpoint=exemplo
  --set uniplusApiHost.migrationJob.enabled=true)
kes=(--set kes.enabled=true --set kes.networkPolicy.enabled=false
  --set kes.vault.address=https://vault.exemplo --set kes.vault.kvEngine=plataforma
  --set kes.vault.transitEngine=plataforma-transit)
falhas=0
total=0

resultado() {
  total=$((total + 1))
  if "$@"; then printf '%s: ok\n' "$1"; else
    printf '%s: FALHOU\n' "$1"; falhas=$((falhas + 1))
  fi
}
render_host() { helm template t apps/uniplus-api-host "${base[@]}" "$@" >"$tmp/saida" 2>"$tmp/erro"; }
render_kes() { helm template t platform/kes "${kes[@]}" "$@" >"$tmp/saida" 2>"$tmp/erro"; }

confere_host() {
  python3 - "$tmp/saida" "$1" <<'PY'
import sys
import yaml

with open(sys.argv[1], encoding='utf-8') as arquivo:
    documentos = [doc for doc in yaml.safe_load_all(arquivo) if doc]
estado = sys.argv[2]
personalizado = estado == 'personalizado'
nome = 't-uniplus-api-host-termos-banca'
servicos = [doc for doc in documentos if doc.get('kind') in ('Deployment', 'Job')]
assert sorted(doc['kind'] for doc in servicos) == ['Deployment', 'Job']
for servico in servicos:
    env = servico['spec']['template']['spec']['containers'][0]['env']
    termos = [item for item in env if item['name'].startswith('TermosDaBanca__')]
    if estado not in ('ligado', 'personalizado'):
        assert not termos
        continue
    assert len(termos) == 4
    entradas = {item['name']: item for item in termos}
    assert set(entradas) == {'TermosDaBanca__AccessKey', 'TermosDaBanca__SecretKey',
                             'TermosDaBanca__BucketDeEnvio', 'TermosDaBanca__BucketDefinitivo'}
    for campo, chave in [('AccessKey', 'ACCESS_KEY'), ('SecretKey', 'SECRET_KEY')]:
        assert entradas['TermosDaBanca__' + campo]['valueFrom']['secretKeyRef'] == {
            'name': nome, 'key': chave}
    assert entradas['TermosDaBanca__BucketDeEnvio']['value'] == ('envio-exemplo' if personalizado else 'uniplus-banca-termos-envio')
    assert entradas['TermosDaBanca__BucketDefinitivo']['value'] == ('definitivo-exemplo' if personalizado else 'uniplus-banca-termos-definitivo')
segredos = [doc for doc in documentos if doc.get('kind') == 'ExternalSecret'
            and doc['metadata']['name'] == nome]
assert len(segredos) == (0 if estado == 'desligado' else 1)
if segredos:
    especificacao = segredos[0]['spec']
    assert especificacao['target']['name'] == nome
    caminho = 'minio/exemplo' if personalizado else 'minio/termos-banca-api'
    assert especificacao['data'] == [
        {'secretKey': 'ACCESS_KEY', 'remoteRef': {'key': caminho, 'property': 'acesso' if personalizado else 'access_key'}},
        {'secretKey': 'SECRET_KEY', 'remoteRef': {'key': caminho, 'property': 'segredo' if personalizado else 'secret_key'}}]
PY
}

desligado() { render_host && confere_host desligado; }
credencial() { render_host --set uniplusApiHost.termosDaBanca.criarCredencial=true && confere_host credencial; }
ligado() { render_host --set uniplusApiHost.termosDaBanca.enabled=true && confere_host ligado; }
personalizado() {
  render_host --set uniplusApiHost.termosDaBanca.enabled=true \
    --set uniplusApiHost.termosDaBanca.bucketDeEnvio=envio-exemplo \
    --set uniplusApiHost.termosDaBanca.bucketDefinitivo=definitivo-exemplo \
    --set uniplusApiHost.externalSecrets.minioTermosDaBanca.vaultPath=minio/exemplo \
    --set uniplusApiHost.externalSecrets.minioTermosDaBanca.accessKeyKey=acesso \
    --set uniplusApiHost.externalSecrets.minioTermosDaBanca.secretKeyKey=segredo && confere_host personalizado
}
sem_external_secrets() {
  if render_host --set uniplusApiHost.termosDaBanca.enabled=true --set uniplusApiHost.externalSecrets.enabled=false; then
    return 1
  fi
  grep -Fq 'uniplusApiHost.termosDaBanca.enabled exige externalSecrets.enabled: o Secret da credencial vem do External Secrets.' "$tmp/erro"
}

confere_kes() {
  python3 - "$tmp/saida" "$1" <<'PY'
import sys
import yaml

with open(sys.argv[1], encoding='utf-8') as arquivo:
    documentos = [doc for doc in yaml.safe_load_all(arquivo) if doc]
configuracoes = [doc for doc in documentos if doc.get('kind') == 'ConfigMap' and 'config.yml' in doc.get('data', {})]
assert len(configuracoes) == 1
politicas = yaml.safe_load(configuracoes[0]['data']['config.yml'])['policy']
assert set(politicas) == {'minio', 'provisioner'}
chaves = ['uniplus-arquivos-candidato']
if sys.argv[2] == 'duas':
    chaves.append('uniplus-documentos-das-bancas')
minio = ['/v1/status'] + [f'/v1/key/{acao}/{chave}' for chave in chaves
                         for acao in ('list', 'generate', 'decrypt', 'bulk/decrypt')]
provisionador = [f'/v1/key/{acao}/{chave}' for chave in chaves for acao in ('create', 'describe')]
assert sorted(politicas['minio']['allow']) == sorted(minio)
assert sorted(politicas['provisioner']['allow']) == sorted(provisionador)
assert politicas['minio']['identities'] == ['${KES_MINIO_IDENTITY}']
assert politicas['provisioner']['identities'] == ['${KES_PROVISIONER_IDENTITY}']
PY
}
chave_padrao() { render_kes && confere_kes uma; }
duas_chaves() { render_kes --set 'kes.outrasChaves[0]=uniplus-documentos-das-bancas' && confere_kes duas; }

resultado desligado
resultado credencial
resultado ligado
resultado personalizado
resultado sem_external_secrets
resultado chave_padrao
resultado duas_chaves
printf 'Total: %s cenários; falhas: %s\n' "$total" "$falhas"
(( falhas == 0 ))
