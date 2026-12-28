#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
source scripts/servicos-no-host/lib-conferencias-minio.sh

mc() {
  case "$*" in
    'encrypt info uniplus/prova-x --json'|'ilm rule export uniplus/prova-x'|'admin user info uniplus novo --json'|'anonymous get uniplus/prova-x --json'|'anonymous get uniplus/nao-existe --json') ;;
    *) printf 'Comando inesperado: %s\n' "$*" >&2; return 2 ;;
  esac
  if [[ "$CANAL" == erro ]]; then printf '%s\n' "$SAIDA" >&2; else printf '%s\n' "$SAIDA"; fi
  return "$CODIGO"
}
falha() { printf '%s\n' "$*" >&2; exit 1; }
log() { printf '%s\n' "$*"; }

total=0
falhas=0
resultado() {
  local nome=$1 esperado=$2
  shift 2
  total=$((total + 1))
  local obtido=0
  ( "$@" ) >/dev/null 2>&1 || obtido=$?
  if [[ "$obtido" == "$esperado" ]]; then
    printf '%s: ok\n' "$nome"
  else
    printf '%s: FALHOU (esperado %s, recebido %s)\n' "$nome" "$esperado" "$obtido"
    falhas=$((falhas + 1))
  fi
}

CANAL=saida CODIGO=0
SAIDA='{"operation":"get","status":"success","bucket":"u/prova-x","permission":"private"}'
resultado bucket_privado 0 conferir_privado prova-x
SAIDA='{"operation":"get","status":"success","bucket":"u/prova-x","permission":"download","anonymous":{"Statement":[{"Action":["s3:GetBucketLocation","s3:ListBucket"],"Effect":"Allow","Principal":{"AWS":["*"]},"Resource":["arn:aws:s3:::prova-x"]},{"Action":["s3:GetObject"],"Effect":"Allow","Principal":{"AWS":["*"]},"Resource":["arn:aws:s3:::prova-x/*"]}],"Version":"2012-10-17"}}'
resultado bucket_aberto 1 conferir_privado prova-x
SAIDA='{}'
resultado acesso_invalido 1 conferir_privado prova-x
CANAL=erro CODIGO=1
SAIDA='{"status":"error","error":{"message":"Unable to get anonymous `` for `u/nao-existe`.","cause":{"message":"The specified bucket does not exist","error":{"Code":"NoSuchBucket","Message":"The specified bucket does not exist","BucketName":"nao-existe","Key":"","Resource":"/nao-existe/","RequestID":"18F57D66B79D010F","HostID":"dd9025bab4ad464b049177c95eb6ebf374d3b3fd1af9251148b658df7ac2e3e8","Region":"","Server":"MinIO"}},"type":"fatal"}}'
resultado bucket_ausente 1 conferir_privado nao-existe

CANAL=erro CODIGO=1
SAIDA='{"status":"error","error":{"message":"Unable to get encryption info","cause":{"message":"The server side encryption configuration was not found","error":{"Code":"ServerSideEncryptionConfigurationNotFoundError","Message":"The server side encryption configuration was not found","BucketName":"prova-x","Key":"","Resource":"/prova-x/","RequestID":"18F57CACEFB4EEA4","HostID":"dd9025bab4ad464b049177c95eb6ebf374d3b3fd1af9251148b658df7ac2e3e8","Region":"","Server":"MinIO"}},"type":"fatal"}}'
resultado cifra_ausente 0 conferir_cifra_antes prova-x chave-a
SAIDA='{"status":"error","error":{"cause":{"error":{"Code":"AccessDenied"}}}}'
resultado cifra_erro 1 conferir_cifra_antes prova-x chave-a
SAIDA='resposta inválida'
resultado cifra_erro_invalido 1 conferir_cifra_antes prova-x chave-a
CANAL=saida CODIGO=0
SAIDA='{"op":"info","status":"success","url":"u/prova-x","encryption":{"algorithm":"aws:kms","keyId":"chave-a"}}'
resultado cifra_igual 0 conferir_cifra_antes prova-x chave-a
resultado cifra_outra_chave 1 conferir_cifra_antes prova-x chave-b
SAIDA='{"op":"info","status":"success","url":"u/prova-x","encryption":{"algorithm":"AES256","keyId":"chave-a"}}'
resultado cifra_outro_algoritmo 1 conferir_cifra_antes prova-x chave-a
SAIDA='{}'
resultado cifra_resposta_invalida 1 conferir_cifra_antes prova-x chave-a

CANAL=erro CODIGO=1
SAIDA='mc: <ERROR> Unable to get lifecycle configuration. The lifecycle configuration does not exist.'
resultado ciclo_ausente 0 conferir_sem_exclusao_automatica prova-x
SAIDA='mc: <ERROR> Access denied.'
resultado ciclo_erro 1 conferir_sem_exclusao_automatica prova-x
CANAL=saida CODIGO=0
SAIDA='{"Rules":[{"Expiration":{"Days":5},"ID":"dcpa6hr312ec73buqedg","Status":"Enabled"}]}'
resultado exclusao_por_dias 1 conferir_sem_exclusao_automatica prova-x
SAIDA='{"Rules":[{"Expiration":{"Date":"2030-01-01T00:00:00Z"},"Status":"Enabled"}]}'
resultado exclusao_por_data 1 conferir_sem_exclusao_automatica prova-x
SAIDA='{"Rules":[{"Expiration":{"ExpiredObjectDeleteMarker":true},"Status":"Enabled"}]}'
resultado exclusao_marcador_expirado 1 conferir_sem_exclusao_automatica prova-x
SAIDA='{"Rules":[{"ID":"a","NoncurrentVersionExpiration":{"NoncurrentDays":3},"Status":"Enabled"},{"Expiration":{"Days":9},"ID":"b","Status":"Disabled"}]}'
resultado exclusao_versao_antiga 1 conferir_sem_exclusao_automatica prova-x
SAIDA='{"Rules":[{"DelMarkerExpiration":{"Days":3},"Status":"Enabled"}]}'
resultado exclusao_marcador 1 conferir_sem_exclusao_automatica prova-x
SAIDA='{"Rules":[{"Expiration":{"Days":9},"ID":"b","Status":"Disabled"}]}'
resultado regra_desligada 0 conferir_sem_exclusao_automatica prova-x
SAIDA='{"Rules":[{"Status":"Enabled","Transition":{"Days":5}}]}'
resultado regra_sem_exclusao 0 conferir_sem_exclusao_automatica prova-x
SAIDA='{}'
resultado ciclo_invalido 1 conferir_sem_exclusao_automatica prova-x

SAIDA='{"status":"success","accessKey":"novo","userStatus":"enabled"}'
resultado usuario_sem_politica 1 tem_politica novo readonly
resultado confere_sem_politica 0 conferir_politicas novo
resultado falta_politica 1 conferir_politicas novo readonly
SAIDA='{"status":"success","accessKey":"novo","userStatus":"enabled","memberOf":[{"name":"grupo-a","policies":["readwrite"]}]}'
resultado usuario_em_grupo 1 conferir_politicas novo
if mensagem=$( (conferir_politicas novo) 2>&1 ); then mensagem=''; fi
resultado mensagem_de_grupo 0 grep -Fq 'a permissão pode vir do grupo' <<<"$mensagem"
SAIDA='{"status":"success","accessKey":"novo","memberOf":[]}'
resultado usuario_sem_grupo 0 conferir_politicas novo
SAIDA='{"status":"success","accessKey":"novo","memberOf":null}'
resultado grupos_invalidos 1 conferir_politicas novo
SAIDA='{"status":"success","accessKey":"novo","policyName":"readonly","userStatus":"enabled"}'
resultado usuario_uma_politica 0 tem_politica novo readonly
resultado confere_uma_politica 0 conferir_politicas novo readonly
resultado nome_contem_outro 1 tem_politica novo read
resultado confere_nome_contem_outro 1 conferir_politicas novo read
SAIDA='{"status":"success","accessKey":"novo","policyName":"readonly,writeonly","userStatus":"enabled"}'
resultado usuario_duas_politicas 0 tem_politica novo writeonly
resultado confere_duas_politicas 0 conferir_politicas novo writeonly readonly
resultado politica_a_mais 1 conferir_politicas novo readonly
SAIDA='{"status":"success","policyName":42}'
resultado politica_invalida 1 tem_politica novo readonly
resultado conferencia_invalida 1 conferir_politicas novo readonly
CANAL=erro CODIGO=1 SAIDA='mc: <ERROR> Access denied.'
resultado consulta_usuario_falha 1 tem_politica novo readonly
resultado conferencia_usuario_falha 1 conferir_politicas novo readonly

printf 'Total: %s cenários; falhas: %s\n' "$total" "$falhas"
(( falhas == 0 ))
