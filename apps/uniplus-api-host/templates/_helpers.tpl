{{/* Fullname com truncate DNS-1123. */}}
{{- define "uniplusApiHost.fullname" -}}
{{- if .Values.uniplusApiHost.fullnameOverride -}}
{{- .Values.uniplusApiHost.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.uniplusApiHost.nameOverride -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "uniplusApiHost.selectorLabels" -}}
app.kubernetes.io/name: {{ default .Chart.Name .Values.uniplusApiHost.nameOverride }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "uniplusApiHost.labels" -}}
{{ include "uniplusApiHost.selectorLabels" . }}
app.kubernetes.io/version: {{ include "uniplusApiHost.versionLabel" . | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end -}}
{{- end -}}

{{/*
Valor de `app.kubernetes.io/version`: a tag da imagem, e não `.Chart.AppVersion`.

O chart versiona a embalagem, e a embalagem quase não muda — `appVersion` está em
0.1.0 desde o começo, enquanto a imagem já vai em v0.8.0. Herdar dali põe um número
errado no label que existe justamente para responder "qual versão fez isto", e label
errado é pior que ausente: a análise de incidente acredita nele.

A tag entra literal, com o `v`. Recortar o prefixo para parecer semver quebraria em
tag que não seja versão (`local-lab`, nos ambientes que sobem imagem construída na
hora), e o valor deixaria de ser o que se digita no `docker pull`.

Por isso este helper RECUSA em vez de sanear. Tag OCI aceita até 128 caracteres e
pode começar com `_`; valor de label para em 63 e precisa começar e terminar com
alfanumérico. Truncar um `sha-<64 hex>` para caber devolveria um label que não
identifica imagem nenhuma — o mesmo defeito que motivou trocar o `appVersion`, por
outro caminho. E copiar verbatim faria o apiserver recusar TODOS os recursos do
chart, com uma mensagem que não aponta para a causa. Falhar no render diz o que
houve e onde.
*/}}
{{- define "uniplusApiHost.versionLabel" -}}
{{- $tag := .Values.uniplusApiHost.image.tag | default .Chart.AppVersion -}}
{{- if not (regexMatch "^[A-Za-z0-9]([-A-Za-z0-9_.]{0,61}[A-Za-z0-9])?$" $tag) -}}
{{- fail (printf "uniplusApiHost.image.tag=%q não serve como valor de label: precisa ter no máximo 63 caracteres, começar e terminar com alfanumérico e usar só letras, dígitos, '-', '_' ou '.'. O label app.kubernetes.io/version carrega a tag literal, e o apiserver recusaria todos os recursos do chart." $tag) -}}
{{- end -}}
{{- $tag -}}
{{- end -}}

{{- define "uniplusApiHost.serviceAccountName" -}}
{{- if .Values.uniplusApiHost.serviceAccount.create -}}
{{- default (printf "%s-sa" (include "uniplusApiHost.fullname" .)) .Values.uniplusApiHost.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.uniplusApiHost.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "uniplusApiHost.migrationServiceAccountName" -}}
{{- if .Values.uniplusApiHost.migrationJob.serviceAccount.use -}}
{{- required "migrationJob.serviceAccount.name é obrigatório quando use=true" .Values.uniplusApiHost.migrationJob.serviceAccount.name -}}
{{- else -}}
{{- include "uniplusApiHost.serviceAccountName" . -}}
{{- end -}}
{{- end -}}

{{- define "uniplusApiHost.googleProxyName" -}}
{{- printf "%s-google-proxy" ((include "uniplusApiHost.fullname" .) | trunc 50 | trimSuffix "-") -}}
{{- end -}}

{{- define "uniplusApiHost.googleProxySelector" -}}
app.kubernetes.io/name: google-workspace-proxy
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "uniplusApiHost.googleProxyLabels" -}}
{{ include "uniplusApiHost.googleProxySelector" . }}
app.kubernetes.io/version: "7.7"
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: uniplus
{{- end -}}

{{- define "uniplusApiHost.googleProxyConfig" -}}
http_port 3128
pid_filename none
coredump_dir /tmp
shutdown_lifetime 1 seconds
access_log none
cache_log /dev/null
cache deny all

acl google_workspace dstdomain -n sts.googleapis.com iamcredentials.googleapis.com oauth2.googleapis.com www.googleapis.com calendar.googleapis.com meet.googleapis.com
acl https port 443
http_access deny !CONNECT
http_access deny !https
http_access allow google_workspace
http_access deny all
{{- end -}}

{{/* Nomes dos Secrets sintetizados pelo ESO. */}}
{{- define "uniplusApiHost.postgresSecretName" -}}
{{ include "uniplusApiHost.fullname" . }}-postgres
{{- end -}}

{{- define "uniplusApiHost.redisSecretName" -}}
{{ include "uniplusApiHost.fullname" . }}-redis
{{- end -}}

{{- define "uniplusApiHost.kafkaSecretName" -}}
{{ include "uniplusApiHost.fullname" . }}-kafka
{{- end -}}

{{- define "uniplusApiHost.registroDeAcessoKafkaSecretName" -}}
{{ include "uniplusApiHost.fullname" . }}-registro-acesso-kafka
{{- end -}}

{{- define "uniplusApiHost.minioSecretName" -}}
{{ include "uniplusApiHost.fullname" . }}-minio
{{- end -}}

{{- define "uniplusApiHost.arquivosDoCandidatoSecretName" -}}
{{ include "uniplusApiHost.fullname" . }}-arquivos-candidato
{{- end -}}

{{- define "uniplusApiHost.termosDaBancaSecretName" -}}
{{ include "uniplusApiHost.fullname" . }}-termos-banca
{{- end -}}

{{- define "uniplusApiHost.smtpSecretName" -}}
{{ include "uniplusApiHost.fullname" . }}-smtp
{{- end -}}

{{- define "uniplusApiHost.oidcSecretName" -}}
{{ include "uniplusApiHost.fullname" . }}-oidc-client
{{- end -}}

{{/* Nome do Secret que o ESO sintetiza a partir de geo.oauth.vaultPath. */}}
{{- define "uniplusApiHost.geoOAuthEsoSecretName" -}}
{{ include "uniplusApiHost.fullname" . }}-geo-oauth
{{- end -}}

{{/* Secret do client M2M do Geo que o processo lê: o existingSecret, quando
     declarado, senão o sintetizado pelo ESO. A precedência do existingSecret
     permite trocar a origem em dois syncs: no primeiro o ESO cria o Secret
     enquanto o pod e o Job de migrate (PreSync, que roda antes de o ESO ser
     aplicado) seguem no existente; no segundo o existingSecret sai. */}}
{{- define "uniplusApiHost.geoOAuthSecretName" -}}
{{- with .Values.uniplusApiHost.geo.oauth -}}
{{- if .existingSecret -}}
{{ .existingSecret }}
{{- else if .vaultPath -}}
{{ include "uniplusApiHost.geoOAuthEsoSecretName" $ }}
{{- else -}}
{{ fail "uniplusApiHost.geo.oauth.vaultPath ou geo.oauth.existingSecret é obrigatório quando geo.oauth.tokenEndpoint está definido." }}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "uniplusApiHost.contasPorCpfEsoSecretName" -}}
{{ include "uniplusApiHost.fullname" . }}-contas-por-cpf
{{- end -}}

{{- define "uniplusApiHost.contasPorCpfSecretName" -}}
{{- .Values.uniplusApiHost.contasPorCpf.existingSecret | trim | default (include "uniplusApiHost.contasPorCpfEsoSecretName" .) -}}
{{- end -}}

{{/*
Variáveis de ambiente do processo da api.

Compartilhadas entre o Deployment e o Job de migration (ADR-0127 do uniplus-api):
os dois sobem a MESMA imagem, e o composition root valida a configuração inteira
no boot — então o Job precisa das mesmas variáveis do Deployment. O que muda
entre eles é só o papel, declarado em `UniPlus__Migrations__Mode`.

Manter isso num lugar só é o que impede o Job de divergir do Deployment em
silêncio, divergência que seria descoberta apenas quando a migration falhasse
por configuração faltando — no pior momento possível.

A indentação aqui é RELATIVA: quem inclui aplica o `nindent` do seu contexto.
Por isso o `toYaml` de `extraEnv` usa `nindent 0` — com 12, somaria à
indentação do include e produziria itens fora da lista.
*/}}
{{- define "uniplusApiHost.env" -}}
# === ASP.NET Core base ===
- name: ASPNETCORE_ENVIRONMENT
  value: {{ .Values.uniplusApiHost.aspnet.environment | quote }}
- name: ASPNETCORE_URLS
  value: {{ .Values.uniplusApiHost.aspnet.urls | quote }}
# === Postgres — banco único `uniplus`, schema-por-módulo (ADR-0097).
# Uma única connection string, UniPlusDb, serve ao contexto único dos módulos
# (ADR-0170), ao outbox Wolverine (schema `wolverine`) e aos health checks;
# cada módulo usa o seu schema dentro do mesmo banco e do mesmo role. ===
- name: POSTGRES_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.postgresSecretName" . }}
      key: POSTGRES_PASSWORD
{{- $db := .Values.uniplusApiHost.database }}
- name: ConnectionStrings__UniPlusDb
  value: "Host={{ $db.host }};Port={{ $db.port }};Database={{ $db.name }};Username={{ $db.username }};Password=$(POSTGRES_PASSWORD){{ with $db.sslMode }};SSL Mode={{ . }}{{ end }}"
# === Redis (Connection string formato StackExchange.Redis) ===
- name: REDIS_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.redisSecretName" . }}
      key: REDIS_PASSWORD
- name: Redis__ConnectionString
  value: "{{ .Values.uniplusApiHost.redis.host }}:{{ .Values.uniplusApiHost.redis.port }},user={{ .Values.uniplusApiHost.redis.username }},password=$(REDIS_PASSWORD){{ if .Values.uniplusApiHost.redis.tls }},ssl=true{{ end }}"
# === MinIO (Storage:* binding) ===
- name: MINIO_ACCESS_KEY
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.minioSecretName" . }}
      key: MINIO_ACCESS_KEY
- name: MINIO_SECRET_KEY
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.minioSecretName" . }}
      key: MINIO_SECRET_KEY
- name: Storage__Endpoint
  value: {{ .Values.uniplusApiHost.storage.endpoint | quote }}
{{- if .Values.uniplusApiHost.storage.useSsl }}
- name: Storage__UseSSL
  value: "true"
{{- end }}
- name: Storage__AccessKey
  value: "$(MINIO_ACCESS_KEY)"
- name: Storage__SecretKey
  value: "$(MINIO_SECRET_KEY)"
- name: Storage__BucketName
  value: {{ .Values.uniplusApiHost.storage.bucketName | quote }}
{{- with .Values.uniplusApiHost.storage.region }}
- name: Storage__Region
  value: {{ . | quote }}
{{- end }}
{{- with .Values.uniplusApiHost.storage.publicEndpoint }}
{{- if contains "://" . }}
{{- fail (printf "uniplusApiHost.storage.publicEndpoint deve ser host[:porta], sem esquema — recebido %q. O HTTPS vem de storage.publicUseSsl; com esquema a API recusa a partida." .) }}
{{- end }}
- name: Storage__PublicEndpoint
  value: {{ . | quote }}
{{- end }}
{{- if .Values.uniplusApiHost.storage.publicUseSsl }}
- name: Storage__PublicUseSSL
  value: "true"
{{- end }}
{{- with .Values.uniplusApiHost.verificacao }}
{{- if .enabled }}
# === Verificação dos arquivos do candidato (ADR-0146 do uniplus-api) ===
- name: ArquivosDoCandidato__AccessKey
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.arquivosDoCandidatoSecretName" $ }}
      key: ACCESS_KEY
- name: ArquivosDoCandidato__SecretKey
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.arquivosDoCandidatoSecretName" $ }}
      key: SECRET_KEY
- name: ArquivosDoCandidato__BucketDeEnvio
  value: {{ .bucketDeEnvio | quote }}
- name: ArquivosDoCandidato__BucketDefinitivo
  value: {{ .bucketDefinitivo | quote }}
- name: RabbitMq__Uri
  valueFrom:
    secretKeyRef:
      name: {{ .rabbitMqSecretName }}
      key: {{ .rabbitMqUriKey }}
{{- end }}
{{- end }}
{{- with .Values.uniplusApiHost.termosDaBanca }}
{{- if .enabled }}
# === Termos assinados das bancas (ADR-0146 do uniplus-api) ===
- name: TermosDaBanca__AccessKey
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.termosDaBancaSecretName" $ }}
      key: ACCESS_KEY
- name: TermosDaBanca__SecretKey
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.termosDaBancaSecretName" $ }}
      key: SECRET_KEY
- name: TermosDaBanca__BucketDeEnvio
  value: {{ .bucketDeEnvio | quote }}
- name: TermosDaBanca__BucketDefinitivo
  value: {{ .bucketDefinitivo | quote }}
{{- end }}
{{- end }}
{{- with .Values.uniplusApiHost.email }}
{{- if .enabled }}
{{- if not .remetente }}
{{- fail "uniplusApiHost.email.remetente é obrigatório quando email.enabled=true (a API recusa a partida sem remetente)." }}
{{- end }}
# === Envio de e-mail (Email:Smtp do uniplus-api) ===
- name: Email__Smtp__Host
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.smtpSecretName" $ }}
      key: SMTP_HOST
- name: Email__Smtp__Usuario
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.smtpSecretName" $ }}
      key: SMTP_USERNAME
- name: Email__Smtp__Senha
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.smtpSecretName" $ }}
      key: SMTP_PASSWORD
- name: Email__Smtp__Porta
  value: {{ .porta | quote }}
- name: Email__Smtp__Seguranca
  value: {{ .seguranca | quote }}
- name: Email__Smtp__Remetente
  value: {{ .remetente | quote }}
{{- with .nomeRemetente }}
- name: Email__Smtp__NomeRemetente
  value: {{ . | quote }}
{{- end }}
{{- end }}
{{- end }}
# === Acervo público (AcervoPublico:* binding, ADR-0132 do uniplus-api) ===
# Fora de Development, a aplicação recusa a partida sem enderecoBase https
# (ValidateOnStart); a mesma regra falha aqui, no render, em vez de virar
# CrashLoopBackOff no pod — ou no Job de migration, que sobe a mesma imagem.
{{- $acervo := .Values.uniplusApiHost.acervoPublico }}
{{- if not $acervo.bucket }}
{{- fail "uniplusApiHost.acervoPublico.bucket é obrigatório (nome do bucket do acervo público, ex.: uniplus-acervo-publico)." }}
{{- end }}
{{- if ne .Values.uniplusApiHost.aspnet.environment "Development" }}
{{- if not $acervo.enderecoBase }}
{{- fail "uniplusApiHost.acervoPublico.enderecoBase é obrigatório fora de Development: é o endereço da borda ao qual a chave do objeto é acrescentada no link público (ex.: https://uniplus-hml.unifesspa.edu.br/acervo). Sem ele a aplicação recusa a partida. Configurar em environments/<env>/values.yaml." }}
{{- end }}
{{- if not (regexMatch "^https://[^/?#]+(/[^?#]*)?$" $acervo.enderecoBase) }}
{{- fail (printf "uniplusApiHost.acervoPublico.enderecoBase deve ser URL absoluta https, sem query nem fragmento, fora de Development — recebido %q." $acervo.enderecoBase) }}
{{- end }}
{{- end }}
- name: AcervoPublico__Bucket
  value: {{ $acervo.bucket | quote }}
- name: AcervoPublico__EnderecoBase
  value: {{ $acervo.enderecoBase | quote }}
# === Avisos do pedido de concessão (Autorizacao:EnderecoDaConfiguracao do uniplus-api) ===
# A aplicação recusa a partida sem o endereço absoluto da Configuração, de onde o
# link do e-mail abre o pedido; a mesma regra falha aqui, no render.
{{- $enderecoDaConfiguracao := .Values.uniplusApiHost.autorizacao.enderecoDaConfiguracao }}
{{- if ne .Values.uniplusApiHost.aspnet.environment "Development" }}
{{- if not (regexMatch "^https://[^/?#]+(/[^?#]*)?$" (default "" $enderecoDaConfiguracao)) }}
{{- fail (printf "uniplusApiHost.autorizacao.enderecoDaConfiguracao é obrigatório fora de Development e deve ser URL absoluta https da Configuração, sem query nem fragmento (ex.: https://uniplus-hml.unifesspa.edu.br/configuracao) — recebido %q. Configurar em environments/<env>/values.yaml." (default "" $enderecoDaConfiguracao)) }}
{{- end }}
{{- end }}
{{- with $enderecoDaConfiguracao }}
- name: Autorizacao__EnderecoDaConfiguracao
  value: {{ . | quote }}
{{- end }}
# === Convite de assinante (Configuracao:ConviteDeAssinante:BaseUrl do uniplus-api) ===
# A aplicação recusa a partida sem o endereço absoluto da tela de aceite; a mesma
# regra falha aqui, na geração do chart, em vez de a partida falhar no cluster.
{{- $conviteBaseUrl := default "" .Values.uniplusApiHost.conviteDeAssinante.baseUrl }}
{{- if ne .Values.uniplusApiHost.aspnet.environment "Development" }}
{{- if not (regexMatch "^https://[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*(:[0-9]+)?(/[^?#]*)?$" $conviteBaseUrl) }}
{{- fail (printf "uniplusApiHost.conviteDeAssinante.baseUrl é obrigatório fora de Development e deve ser URL absoluta https da tela de aceite, sem query nem fragmento (ex.: https://uniplus-hml.unifesspa.edu.br/assinantes/aceite) — recebido %q. Configurar em environments/<env>/values.yaml." $conviteBaseUrl) }}
{{- end }}
{{- end }}
{{- with $conviteBaseUrl }}
- name: Configuracao__ConviteDeAssinante__BaseUrl
  value: {{ . | quote }}
{{- end }}
# === Limite de consultas de conta (Selecao:LimiteDeConsultasDeConta do uniplus-api) ===
# A aplicação não tem padrão no código e recusa a partida sem a quantidade e a duração;
# o chart só confere que os dois vieram preenchidos, e a faixa de cada um é conferida pela
# API na subida.
{{- $selecao := .Values.uniplusApiHost.selecao }}
{{- if not (kindIs "map" $selecao) }}{{- $selecao = dict }}{{- end }}
{{- $limiteDeConsultas := dig "limiteDeConsultasDeConta" dict $selecao }}
{{- if not (kindIs "map" $limiteDeConsultas) }}{{- $limiteDeConsultas = dict }}{{- end }}
{{- $quantidadeDoLimite := dig "quantidade" "" $limiteDeConsultas }}
{{- /* O YAML entrega todo número como float64: só o inteiro vira "60"; o fracionado segue como veio, para a API recusar. */}}
{{- if and (kindIs "float64" $quantidadeDoLimite) (eq $quantidadeDoLimite (float64 (int64 $quantidadeDoLimite))) }}
{{- $quantidadeDoLimite = printf "%d" (int64 $quantidadeDoLimite) }}
{{- else }}
{{- $quantidadeDoLimite = printf "%v" $quantidadeDoLimite }}
{{- end }}
{{- $duracaoDoLimite := toString (dig "duracao" "" $limiteDeConsultas) }}
{{- if or (eq $quantidadeDoLimite "") (eq $duracaoDoLimite "") }}
{{- fail (printf "uniplusApiHost.selecao.limiteDeConsultasDeConta.quantidade e .duracao são obrigatórios e não podem ficar vazios (quantidade %q, duracao %q). Configurar em environments/<env>/values.yaml." $quantidadeDoLimite $duracaoDoLimite) }}
{{- end }}
- name: Selecao__LimiteDeConsultasDeConta__Quantidade
  value: {{ $quantidadeDoLimite | quote }}
- name: Selecao__LimiteDeConsultasDeConta__Duracao
  value: {{ $duracaoDoLimite | quote }}
{{- $confirmacao := dig "confirmacaoDoEmailDaBanca" dict $selecao }}
{{- if not (kindIs "map" $confirmacao) }}{{- $confirmacao = dict }}{{- end }}
{{- $pedido := dig "pedidoDeConfirmacao" "" $confirmacao }}
{{- if or (eq $pedido nil) (and (kindIs "string" $pedido) (eq $pedido "")) }}{{- $pedido = "INDISPONIVEL" }}{{- end }}
{{- if not (has $pedido (list "INDISPONIVEL" "OPCIONAL" "OBRIGATORIO")) }}
{{- fail (printf "uniplusApiHost.selecao.confirmacaoDoEmailDaBanca.pedidoDeConfirmacao aceita INDISPONIVEL, OPCIONAL ou OBRIGATORIO; recebido: %v" $pedido) }}
{{- end }}
{{- if and (ne $pedido "INDISPONIVEL") (not .Values.uniplusApiHost.email.enabled) }}
{{- fail (printf "uniplusApiHost.selecao.confirmacaoDoEmailDaBanca.pedidoDeConfirmacao %s exige uniplusApiHost.email.enabled como true" $pedido) }}
{{- end }}
- name: Selecao__ConfirmacaoDoEmailDaBanca__PedidoDeConfirmacao
  value: {{ $pedido | quote }}
{{- $aviso := dig "avisoDaSessao" dict $selecao }}
{{- if not (kindIs "map" $aviso) }}{{- $aviso = dict }}{{- end }}
{{- $endereco := dig "enderecoDosAgendamentos" "" $aviso }}
{{- if eq $endereco nil }}{{- $endereco = "" }}{{- end }}
{{- if not (and (kindIs "string" $endereco) (eq $endereco "")) }}
{{- if not (and (kindIs "string" $endereco) (regexMatch `^https://[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*(:[0-9]+)?(/[^?#[:space:]\\]*)?$` $endereco)) }}
{{- $recebido := printf "%v" $endereco }}
{{- if contains "@" $recebido }}{{- $recebido = "valor omitido" }}{{- end }}
{{- fail (printf "uniplusApiHost.selecao.avisoDaSessao.enderecoDosAgendamentos deve ser uma URL absoluta https, sem credenciais, parâmetros ou fragmento; recebido: %s" $recebido) }}
{{- end }}
{{- $autoridadeDoAviso := regexFind `^https://[^/]+` $endereco }}
{{- if regexMatch `(?i)^https://meet\.google\.com(:|$)` $autoridadeDoAviso }}
{{- fail (printf "uniplusApiHost.selecao.avisoDaSessao.enderecoDosAgendamentos não pode apontar para o Google Meet; recebido: %s" $endereco) }}
{{- end }}
{{- $portaDoAviso := regexFind `:[0-9]+$` $autoridadeDoAviso }}
{{- if and $portaDoAviso (not (regexMatch `^:0*([1-9][0-9]{0,3}|[1-5][0-9]{4}|6[0-4][0-9]{3}|65[0-4][0-9]{2}|655[0-2][0-9]|6553[0-5])$` $portaDoAviso)) }}
{{- fail (printf "uniplusApiHost.selecao.avisoDaSessao.enderecoDosAgendamentos deve ter porta entre 1 e 65535; recebido: %s" $endereco) }}
{{- end }}
- name: Selecao__AvisoDaSessao__EnderecoDosAgendamentos
  value: {{ $endereco | quote }}
{{- end }}
{{- if .Values.uniplusApiHost.oidc.enabled }}
# === OIDC (Auth:* binding — bearer validation apenas; o host não
# se autentica como client M2M contra nada — Schema Registry/Kafka
# ficam desligados nesta leva, então não há client_secret a injetar). ===
- name: Auth__Authority
  value: {{ .Values.uniplusApiHost.oidc.issuerUri | quote }}
- name: Auth__Audience
  value: {{ .Values.uniplusApiHost.oidc.audience | quote }}
{{- end }}
# === Cifragem (UniPlus:Encryption) ===
# Provider=local exige LocalKey via env/Secret; Provider=vault exige
# VaultAddress, VaultTransitMount e KubernetesRole bound à ServiceAccount deste
# Deployment.
- name: UniPlus__Encryption__Provider
  value: {{ .Values.uniplusApiHost.encryption.provider | quote }}
{{- if eq .Values.uniplusApiHost.encryption.provider "vault" }}
- name: UniPlus__Encryption__VaultAddress
  value: {{ .Values.uniplusApiHost.encryption.vaultAddress | quote }}
- name: UniPlus__Encryption__VaultTransitMount
  value: {{ .Values.uniplusApiHost.encryption.vaultTransitMount | quote }}
- name: UniPlus__Encryption__KubernetesRole
  value: {{ .Values.uniplusApiHost.encryption.kubernetesRole | quote }}
{{- end }}
{{- with .Values.uniplusApiHost.geo }}
{{- if .baseUrl }}
# === Geo — conferência do endereço do candidato (uniplus-api#1865) ===
# A API não sobe sem Geo__BaseUrl. O token client_credentials é pedido ao
# Keycloak com o client M2M; o client_secret vem do Vault (ExternalSecret) ou
# de um Secret existente.
- name: Geo__BaseUrl
  value: {{ .baseUrl | quote }}
{{- if .oauth.tokenEndpoint }}
- name: Geo__OAuth__TokenEndpoint
  value: {{ .oauth.tokenEndpoint | quote }}
- name: Geo__OAuth__ClientId
  value: {{ .oauth.clientId | quote }}
- name: Geo__OAuth__ClientSecret
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.geoOAuthSecretName" $ | quote }}
      key: {{ .oauth.clientSecretKey | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- $contas := .Values.uniplusApiHost.contasPorCpf }}
{{- range $campo := list "baseUrl" "caminhoDaConsulta" "tokenEndpoint" "clientId" "vaultPath" "existingSecret" }}
{{- if and (not $contas.enabled) (not (empty (index $contas $campo))) }}
{{- fail (printf "uniplusApiHost.contasPorCpf.%s está preenchido mas contasPorCpf.enabled é false; ligue ou limpe o campo." $campo) }}
{{- end }}
{{- end }}
{{- if $contas.enabled }}
{{- range $campo := list "baseUrl" "caminhoDaConsulta" "tokenEndpoint" "clientId" }}
{{- if empty (trim (toString (index $contas $campo))) }}
{{- fail (printf "uniplusApiHost.contasPorCpf.%s é obrigatório quando a consulta está ligada." $campo) }}
{{- end }}
{{- end }}
{{- if not (or (trim $contas.vaultPath) (trim $contas.existingSecret)) }}
{{- fail "uniplusApiHost.contasPorCpf.vaultPath ou existingSecret é obrigatório quando a consulta está ligada." }}
{{- end }}
{{- $existingSecret := trim $contas.existingSecret }}
{{- if empty (trim $contas.clientSecretKey) }}
{{- fail "uniplusApiHost.contasPorCpf.clientSecretKey é obrigatório quando a consulta está ligada e não pode conter apenas espaços." }}
{{- end }}
{{- if and (trim $contas.vaultPath) (empty (trim $contas.vaultProperty)) }}
{{- fail "uniplusApiHost.contasPorCpf.vaultProperty é obrigatório quando vaultPath é usado e não pode conter apenas espaços." }}
{{- end }}
{{- range $campo := list "clientSecretKey" "vaultProperty" }}
{{- $valor := index $contas $campo }}
{{- if and (or (eq $campo "clientSecretKey") (trim $contas.vaultPath)) (or (gt (len $valor) 253) (not (regexMatch `^[-._a-zA-Z0-9]+$` $valor)) (eq $valor ".") (eq $valor "..")) }}
{{- fail (printf "uniplusApiHost.contasPorCpf.%s deve ser uma chave de Secret válida (até 253 caracteres, letras, dígitos, -, _ ou ., exceto . e ..)." $campo) }}
{{- end }}
{{- end }}
{{- if and $existingSecret (or (gt (len $contas.existingSecret) 253) (not (regexMatch `^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$` $contas.existingSecret))) }}
{{- fail "uniplusApiHost.contasPorCpf.existingSecret deve ser um nome DNS válido de até 253 caracteres." }}
{{- end }}
{{- if and (trim $contas.vaultPath) (not $existingSecret) (not .Values.uniplusApiHost.externalSecrets.enabled) }}
{{- fail "O chart não criaria o Secret; ligue uniplusApiHost.externalSecrets.enabled ou use existingSecret." }}
{{- end }}
{{- range $campo := list "baseUrl" "tokenEndpoint" }}
{{- $url := index $contas $campo }}
{{- $porta := `(:([1-9][0-9]{0,3}|[1-5][0-9]{4}|6[0-4][0-9]{3}|65[0-4][0-9]{2}|655[0-2][0-9]|6553[0-5]))?` }}
{{- $host := `[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?` }}
{{- $octeto := `(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])` }}
{{- $ipv4 := printf `%s(\.%s){3}` $octeto $octeto }}
{{- $padrao := printf `^(https://%s%s|http://(?i:localhost|127\.0\.0\.1|\[::1\])%s)([/?#].*)?$` $host $porta $porta }}
{{- $autoridade := regexFind `^[^/]+://[^/?#]+` $url }}
{{- $ipv4Invalido := and (regexMatch `^https://[0-9.]+(:|[/?#]|$)` $url) (contains "." $autoridade) (not (regexMatch (printf `^https://%s%s([/?#].*)?$` $ipv4 $porta) $url)) }}
{{- if or (not (regexMatch $padrao $url)) (contains ".." $autoridade) $ipv4Invalido }}
{{- fail (printf "uniplusApiHost.contasPorCpf.%s deve ser URL absoluta HTTPS com nome de host ou IPv4, ou HTTP local, e não pode ter usuário nem senha." $campo) }}
{{- end }}
{{- end }}
{{- if or (not (hasPrefix "/" $contas.caminhoDaConsulta)) (hasPrefix "//" $contas.caminhoDaConsulta) (contains "?" $contas.caminhoDaConsulta) (contains "#" $contas.caminhoDaConsulta) }}
{{- fail "uniplusApiHost.contasPorCpf.caminhoDaConsulta deve começar por uma barra e não conter consulta ou fragmento." }}
{{- end }}
{{- range $campo := list "tempoMaximoDeEsperaEmSegundos" "margemDeRenovacaoDoTokenEmSegundos" }}
{{- $valor := index $contas $campo }}
{{- $texto := toString $valor }}
{{- $limite := 2147483647 }}
{{- if eq $campo "tempoMaximoDeEsperaEmSegundos" }}
{{- $limite = 2147483 }}
{{- end }}
{{- if or (not (regexMatch `^[0-9]+$` $texto)) (gt (len $texto) 10) (le (int64 $texto) 0) (gt (int64 $texto) (int64 $limite)) }}
{{- fail (printf "uniplusApiHost.contasPorCpf.%s deve ser inteiro de 1 a %d." $campo $limite) }}
{{- end }}
{{- end }}
{{- range $campo := list "BaseUrl" "CaminhoDaConsulta" "TokenEndpoint" "ClientId" "TempoMaximoDeEsperaEmSegundos" "MargemDeRenovacaoDoTokenEmSegundos" }}
- name: ContasPorCpf__{{ $campo }}
  value: {{ index $contas (printf "%s%s" (lower (substr 0 1 $campo)) (substr 1 (len $campo) $campo)) | quote }}
{{- end }}
- name: ContasPorCpf__ClientSecret
  valueFrom:
    secretKeyRef:
      name: {{ include "uniplusApiHost.contasPorCpfSecretName" . | quote }}
      key: {{ $contas.clientSecretKey | quote }}
{{- end }}
{{- if .Values.uniplusApiHost.otel.enabled }}
# === OpenTelemetry (ADR-0018) ===
- name: OTEL_EXPORTER_OTLP_ENDPOINT
  value: {{ .Values.uniplusApiHost.otel.exporter.endpoint | quote }}
- name: OTEL_EXPORTER_OTLP_PROTOCOL
  value: {{ .Values.uniplusApiHost.otel.exporter.protocol | quote }}
{{- if .Values.uniplusApiHost.otel.resource.serviceName }}
- name: OTEL_SERVICE_NAME
  value: {{ .Values.uniplusApiHost.otel.resource.serviceName | quote }}
{{- end }}
{{- else }}
- name: Observability__Enabled
  value: "false"
{{- end }}
{{- range $i, $origin := .Values.uniplusApiHost.cors.allowedOrigins }}
- name: Cors__AllowedOrigins__{{ $i }}
  value: {{ $origin | quote }}
{{- end }}
{{- range $i, $rede := .Values.uniplusApiHost.reverseProxy.trustedNetworks }}
- name: ReverseProxy__TrustedNetworks__{{ $i }}
  value: {{ $rede | quote }}
{{- end }}
{{- with .Values.uniplusApiHost.geradorPdf.endereco }}
{{- if and (not (hasPrefix "https://" .)) (not $.Values.uniplusApiHost.geradorPdf.permiteSemTlsComDadosFicticios) }}
{{- fail "uniplusApiHost.geradorPdf.endereco exige https: o conteúdo enviado ao serviço tem dado pessoal." }}
{{- end }}
- name: GeradorDePdf__Endereco
  value: {{ . | quote }}
{{- end }}
{{- with .Values.uniplusApiHost.extraEnv }}
{{- toYaml . | nindent 0 }}
{{- end }}
{{- end }}

{{/*
  Referência da imagem. Com image.digest preenchido, a imagem é puxada pelo
  digest e a tag só identifica a versão: uma tag movida no registro não troca o
  que roda. O digest precisa ser sha256 completo.
*/}}
{{- define "uniplusApiHost.imagem" -}}
{{- $img := .Values.uniplusApiHost.image -}}
{{- $ref := printf "%s/%s:%s" $img.registry $img.repository $img.tag -}}
{{- $digest := $img.digest -}}
{{- if not (or (kindIs "invalid" $digest) (eq (toString $digest) "")) -}}
{{- if not (and (kindIs "string" $digest) (regexMatch "^sha256:[0-9a-f]{64}$" $digest)) -}}
{{- fail (printf "uniplusApiHost.image.digest=%q não é um digest sha256 completo" (toString $digest)) -}}
{{- end -}}
{{- $ref = printf "%s@%s" $ref $digest -}}
{{- end -}}
{{- $ref -}}
{{- end -}}
