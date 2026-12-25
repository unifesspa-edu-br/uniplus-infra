#!/usr/bin/env bash
# Página de manutenção do Uni+: mostra a página a quem está fora da rede da universidade e devolve 503 na API.
#
#   manutencao.sh <hml|prd> ver        mostra o que a equipe e o público recebem
#   manutencao.sh <hml|prd> preparar   sobe a página ou troca o horário dela, sem mudar nenhuma rota
#   manutencao.sh <hml|prd> fechar     liga as rotas, confere e arma a reabertura automática
#   manutencao.sh <hml|prd> abrir      desliga as rotas; pode ser repetido
#   manutencao.sh <hml|prd> retirar    apaga a página, depois de aberto
#   manutencao.sh <hml|prd> manifestos <pagina|rotas>   só imprime
#
# Variáveis:
#   RETORNO   (preparar) previsão de retorno, com fuso: 2030-01-15T12:00:00-03:00
#   REABRE    (fechar) minutos até a reabertura automática, ou "nunca" quando há gente acompanhando até o fim
#   CONFIRMA  (fechar) "fechar o acesso em hml" ou "fechar o acesso em prd"
#   EQUIPE    (fechar) endereços que continuam entrando, além das VPN administrativas: "200.139.48.10/32 ..."
#   VM        usuário@máquina do K3s
#   FORA      usuário@máquina fora da rede da universidade, para conferir o que o público recebe
set -euo pipefail
shopt -s inherit_errexit
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AMBIENTE=${1:-} ACAO=${2:-}
NOME=pagina-de-manutencao
# VPN administrativas do CTIC. A rede da universidade fica de fora: nela também há candidatos.
FAIXAS=(192.168.90.0/24 192.168.100.0/24)
read -ra DA_EQUIPE <<<"${EQUIPE:-}"
# Identifica este fechamento: a reabertura automática só apaga a rota dele, nunca a de outro.
FECHAMENTO="f$(date +%s)-$$"
parar() { printf 'PAREI: %s\n' "$*" >&2; exit 1; }
for faixa in "${DA_EQUIPE[@]}"; do
  [[ "$faixa" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}/(2[4-9]|3[0-2])$ ]] || parar "EQUIPE: use endereço com máscara de /24 a /32, não $faixa"
done
FAIXAS+=("${DA_EQUIPE[@]}")
case "$AMBIENTE" in
  hml) WEB=uniplus-hml.unifesspa.edu.br API=uniplus-api-hml.unifesspa.edu.br CERTIFICADO=uniplus-hml-unifesspa-tls ;;
  prd) WEB=uniplus.unifesspa.edu.br API=uniplus-api.unifesspa.edu.br CERTIFICADO=uniplus-unifesspa-tls ;;
  *) sed -n '2,18p' "${BASH_SOURCE[0]}"; exit 2 ;;
esac
na_vm() { ssh -o BatchMode=yes -o ConnectTimeout=10 "${VM:?informe VM=usuário@máquina}" "$@"; }
kube() { na_vm "sudo -n kubectl -n uniplus $*"; }

# Endereços de fora das faixas, como condição de rota.
# shellcheck disable=SC2016 # as crases são da regra do Traefik
de_fora() { local f; for f in "${FAIXAS[@]}"; do printf ' && !ClientIP(`%s`)' "$f"; done; }

rotas() {
  local fora; fora=$(de_fora)
  cat <<Y
apiVersion: traefik.io/v1alpha1
kind: IngressRoute
metadata: {name: $NOME, namespace: uniplus, labels: {fechamento: $FECHAMENTO}}
spec:
  entryPoints: [websecure]
  routes:
    - match: Host(\`$WEB\`) && !PathPrefix(\`/acervo\`)$fora
      kind: Rule
      priority: 100000
      services: [{name: $NOME, port: 8080}]
    - match: Host(\`$API\`) && PathPrefix(\`/api\`)$fora
      kind: Rule
      priority: 100000
      services: [{name: $NOME, port: 8080}]
  tls: {secretName: $CERTIFICADO}
Y
}

# preenche <arquivo>: troca os campos pelo horário de retorno e pelo endereço da web.
preenche() {
  python3 - "$AQUI/$1" "${RETORNO:?informe RETORNO, ex.: 2030-01-15T12:00:00-03:00}" "$WEB" <<'P'
import sys, datetime, email.utils
t = datetime.datetime.fromisoformat(sys.argv[2])
if t.utcoffset() is None: sys.exit('RETORNO precisa do fuso, ex.: 2030-01-15T12:00:00-03:00')
b = t.astimezone(datetime.timezone(datetime.timedelta(hours=-3)))
extenso = f"{b:%d/%m/%Y}, às {b.hour}h" + (f"{b.minute:02d}" if b.minute else "")
http = email.utils.format_datetime(t.astimezone(datetime.timezone.utc), usegmt=True)
s = open(sys.argv[1], encoding='utf-8').read()
print(s.replace('@RETORNO_POR_EXTENSO@', extenso).replace('@RETORNO_HTTP@', http).replace('@HOST_DA_WEB@', sys.argv[3]), end='')
P
}

# pagina <imagem>: usa a imagem do Portal que já está na máquina, só pelo nginx que ela traz.
pagina() {
  local html conf soma
  html=$(preenche pagina.html | sed 's/^/    /'); conf=$(preenche nginx.conf | sed 's/^/    /')
  soma=$(printf '%s%s' "$html" "$conf" | sha256sum | cut -c1-16)
  cat <<Y
apiVersion: v1
kind: ConfigMap
metadata: {name: $NOME, namespace: uniplus}
data:
  pagina.html: |
$html
  default.conf: |
$conf
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: $NOME, namespace: uniplus}
spec:
  replicas: 2
  selector: {matchLabels: {app.kubernetes.io/name: $NOME}}
  template:
    metadata:
      labels: {app.kubernetes.io/name: $NOME}
      annotations: {conteudo: "$soma"}
    spec:
      automountServiceAccountToken: false
      securityContext: {runAsNonRoot: true, runAsUser: 101, runAsGroup: 101, seccompProfile: {type: RuntimeDefault}}
      containers:
        - name: nginx
          image: $1
          imagePullPolicy: IfNotPresent
          command: [nginx, -g, daemon off;]
          ports: [{containerPort: 8080}]
          readinessProbe: {httpGet: {path: /saude, port: 8080}, periodSeconds: 2}
          resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {cpu: 250m, memory: 64Mi}}
          securityContext: {allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: {drop: [ALL]}}
          volumeMounts:
            - {name: conteudo, mountPath: /pagina/pagina.html, subPath: pagina.html}
            - {name: conteudo, mountPath: /etc/nginx/conf.d/default.conf, subPath: default.conf}
            - {name: temporarios, mountPath: /tmp}
      volumes:
        - {name: conteudo, configMap: {name: $NOME}}
        - {name: temporarios, emptyDir: {}}
---
apiVersion: v1
kind: Service
metadata: {name: $NOME, namespace: uniplus}
spec:
  selector: {app.kubernetes.io/name: $NOME}
  ports: [{port: 8080}]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: $NOME, namespace: uniplus}
spec:
  podSelector: {matchLabels: {app.kubernetes.io/name: $NOME}}
  policyTypes: [Ingress, Egress]
  ingress:
    - from: [{namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: traefik}}}]
      ports: [{port: 8080}]
Y
}

CAMINHOS=("$WEB/portal/" "$WEB/selecao/" "$WEB/configuracao/" "$WEB/ingresso/" "$API/api/selecao/processos-seletivos" "$API/openapi/selecao.json")
consulta() { printf "for u in %s; do printf '  %%s %%s\\\\n' \"\$(curl -s -o /dev/null -m 10 -w '%%{http_code}' https://\$u)\" \$u; done" "${CAMINHOS[*]}"; }
# de_fora_recebe <endereço>: "pagina" quando a resposta é o 503 desta manutenção; senão, o código HTTP ou "nada".
de_fora_recebe() {
  local r codigo
  r=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "${FORA:?informe FORA=usuário@máquina fora da rede da universidade}" "curl -s -o /dev/null -D - -m 5 https://$1" </dev/null) || { echo nada; return 0; }
  r=${r//$'\r'/}; codigo=$(awk 'NR == 1 { print $2 }' <<<"$r")
  if [[ "$codigo" == 503 ]] && grep -qi '^x-manutencao: sim$' <<<"$r"; then echo pagina; else echo "${codigo:-nada}"; fi
}
ver() {
  printf 'Desta máquina:\n'; bash -c "$(consulta)"
  printf 'De fora da rede da universidade:\n'; ssh -o BatchMode=yes "${FORA:?informe FORA=usuário@máquina}" "$(consulta)" </dev/null
}
# espera <pagina|200>: o público passa a receber isso no Portal e na API.
espera() {
  local inicio=$SECONDS web='' api=''
  while ((SECONDS - inicio < 60)); do
    web=$(de_fora_recebe "$WEB/portal/"); api=$(de_fora_recebe "$API/api/selecao/processos-seletivos")
    if [[ "$web $api" == "$1 $1" ]]; then printf 'O público recebe %s no Portal e na API; levou até %s s.\n' "$1" "$((SECONDS - inicio))"; return 0; fi
    sleep 1
  done
  printf 'Depois de 60 s o público recebe %s no Portal e %s na API; o esperado é %s.\n' "$web" "$api" "$1" >&2; return 1
}
rota_ligada() {
  local saida
  saida=$(kube "get ingressroute $NOME --ignore-not-found -o name" </dev/null) || parar 'não consegui consultar as rotas; nada mais foi feito'
  [[ -n "$saida" ]]
}
# abrir [rótulo]: sem rótulo, apaga a rota de qualquer fechamento; com rótulo, só a daquele.
abrir() {
  local qual=$NOME; [[ -z "${1:-}" ]] || qual="-l fechamento=$1"
  kube "delete ingressroute $qual --ignore-not-found" </dev/null ||
    parar 'não confirmei que a rota foi apagada: trate o acesso como FECHADO e rode abrir de novo, ou apague na máquina do K3s (README)'
  espera 200 || parar 'a rota foi apagada, mas o público não recebe 200: confira o Portal e a API'
}
# Depois do prazo, apaga só a rota deste fechamento. Se ela já não existe, não faz nada.
armar_reabertura() {
  na_vm "sudo -n systemd-run --unit=$NOME-$FECHAMENTO --on-active=${REABRE}m /usr/local/bin/kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml -n uniplus delete ingressroute -l fechamento=$FECHAMENTO --ignore-not-found" </dev/null &&
    na_vm "systemctl is-active --quiet $NOME-$FECHAMENTO.timer" </dev/null
}
desfazer() { printf '%s; desfazendo.\n' "$1" >&2; abrir "$FECHAMENTO"; trap - EXIT; parar "$1; o acesso foi reaberto"; }

case "$ACAO" in
  ver) ver ;;
  manifestos)
    case "${3:-}" in rotas) rotas ;; pagina) pagina "${IMAGEM:-imagem-do-portal}" ;; *) exit 2 ;; esac ;;
  preparar)
    imagem=$(kube "get deploy uniplus-web-uniplus-web-portal -o jsonpath='{.spec.template.spec.containers[0].image}'" </dev/null)
    [[ "$imagem" == ghcr.io/unifesspa-edu-br/uniplus-portal:* ]] || parar "imagem do Portal inesperada: $imagem"
    pagina "$imagem" | kube 'apply -f -'
    kube "rollout status deploy/$NOME --timeout=60s" </dev/null ;;
  fechar)
    [[ "${CONFIRMA:-}" == "fechar o acesso em $AMBIENTE" ]] || parar "falta CONFIRMA=\"fechar o acesso em $AMBIENTE\""
    [[ "${REABRE:-}" =~ ^([1-9][0-9]*|nunca)$ ]] || parar 'falta REABRE: minutos ou nunca'
    [[ -n "${FORA:-}" ]] || parar 'falta FORA, para conferir o que o público recebe'
    kube "rollout status deploy/$NOME --timeout=10s" </dev/null || parar 'a página não está pronta: rode preparar antes'
    if rota_ligada; then parar 'já está fechado: rode abrir antes de fechar de novo'; fi
    rotas | kube 'create --dry-run=server -f -' || parar 'o servidor recusou as rotas; nada mudou'
    trap 'printf "ATENÇÃO: interrompido no meio do fechamento. Trate o acesso como FECHADO, sem reabertura automática, e rode abrir.\n" >&2' EXIT
    # create, e não apply: de dois fechamentos ao mesmo tempo, só um cria a rota.
    rotas | kube 'create -f -' || desfazer 'não confirmei a criação das rotas'
    espera pagina || desfazer 'o público não recebeu a página'
    [[ "$REABRE" == nunca ]] || armar_reabertura || desfazer 'não confirmei a reabertura automática'
    trap - EXIT
    if [[ "$REABRE" == nunca ]]; then printf 'Fechado. NÃO reabre sozinho: rode abrir ao terminar.\n'
    else printf 'Fechado. Reabre sozinho em %s min.\n' "$REABRE"; fi
    ver ;;
  abrir) abrir; ver ;;
  retirar)
    if rota_ligada; then parar 'as rotas ainda estão ligadas: rode abrir antes'; fi
    kube "delete deploy,service,networkpolicy,configmap $NOME --ignore-not-found" </dev/null ;;
  *) sed -n '2,18p' "${BASH_SOURCE[0]}"; exit 2 ;;
esac
