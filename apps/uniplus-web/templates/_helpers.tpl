{{/*
  Fullname-base do release. Cada app web (portal/seleção/ingresso) é um
  Deployment separado com sufixo do app: `<release>-<chart>-<app>`.

  Truncate aplicado em camadas para garantir DNS-1123 (≤63 chars) tanto no
  fullname-base quanto no nome final concatenado com o app.
*/}}
{{- define "uniplusWeb.fullname" -}}
{{- if .Values.uniplusWeb.fullnameOverride -}}
{{- .Values.uniplusWeb.fullnameOverride | trunc 53 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.uniplusWeb.nameOverride -}}
{{- printf "%s-%s" .Release.Name $name | trunc 53 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/*
  Per-app fullname: `<fullname>-<app>`.

  Recebe um dict com `ctx` (root context) e `app` (nome do app — portal/
  selecao/ingresso). Trunca a 63 chars para não exceder limite DNS-1123.
*/}}
{{- define "uniplusWeb.appFullname" -}}
{{- printf "%s-%s" (include "uniplusWeb.fullname" .ctx) .app | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
  Selector labels comuns a todo o chart, mais o sufixo `app.kubernetes.io/
  component-instance` que distingue os 3 deployments dentro do release.
*/}}
{{- define "uniplusWeb.selectorLabels" -}}
{{- $name := default .ctx.Chart.Name .ctx.Values.uniplusWeb.nameOverride -}}
app.kubernetes.io/name: {{ $name }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
app.kubernetes.io/component-instance: {{ .app }}
{{- end -}}

{{- define "uniplusWeb.labels" -}}
{{ include "uniplusWeb.selectorLabels" . }}
app.kubernetes.io/version: {{ .ctx.Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .ctx.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .ctx.Chart.Name .ctx.Chart.Version | replace "+" "_" }}
{{- with .ctx.Values.uniplusWeb.commonLabels }}
{{ toYaml . }}
{{- end -}}
{{- end -}}

{{- define "uniplusWeb.serviceAccountName" -}}
{{- if .ctx.Values.uniplusWeb.serviceAccount.create -}}
{{- default (printf "%s-sa" (include "uniplusWeb.appFullname" .)) .ctx.Values.uniplusWeb.serviceAccount.name -}}
{{- else -}}
{{- default "default" .ctx.Values.uniplusWeb.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{/*
  Image fully-qualified: registry/repository/<image>:<tag>.
  Resolve tag com fallback `apps.<name>.tag` → `image.tag` → `Chart.AppVersion`.
  Com `apps.<name>.digest` preenchido, a imagem é puxada por tag@digest: uma tag
  movida no registro não troca o que roda.
*/}}
{{- define "uniplusWeb.image" -}}
{{- $img := .appCfg.image -}}
{{- $tag := .appCfg.tag | default .ctx.Values.uniplusWeb.image.tag | default .ctx.Chart.AppVersion -}}
{{- $ref := printf "%s/%s/%s:%s" .ctx.Values.uniplusWeb.image.registry .ctx.Values.uniplusWeb.image.repository $img $tag -}}
{{- $digest := .appCfg.digest -}}
{{- if not (or (kindIs "invalid" $digest) (eq (toString $digest) "")) -}}
{{- if not (and (kindIs "string" $digest) (regexMatch "^sha256:[0-9a-f]{64}$" $digest)) -}}
{{- fail (printf "uniplusWeb.apps.<app>.digest=%q não é um digest sha256 completo" (toString $digest)) -}}
{{- end -}}
{{- $ref = printf "%s@%s" $ref $digest -}}
{{- end -}}
{{- $ref -}}
{{- end -}}

{{/*
  ConfigMap nome (runtime-config.json) per-app.
*/}}
{{- define "uniplusWeb.runtimeConfigMapName" -}}
{{ include "uniplusWeb.appFullname" . }}-runtime-config
{{- end -}}

{{/*
  Aviso do sistema em JSON, ou vazio quando não há aviso ou a aplicação não o recebe
  (`apps.<name>.recebeAvisoDoSistema: false`). Um aviso incompleto é recusado aqui
  porque a aplicação web o ignora sem mostrar erro.
*/}}
{{- define "uniplusWeb.avisoDoSistema" -}}
{{- $aviso := .ctx.Values.uniplusWeb.avisoDoSistema -}}
{{- if $aviso -}}
{{- if not (kindIs "map" $aviso) -}}
{{- fail "uniplusWeb.avisoDoSistema precisa ter texto, exibirDe e exibirAte" -}}
{{- end -}}
{{- $texto := $aviso.texto | default "" -}}
{{- $de := $aviso.exibirDe | default "" -}}
{{- $ate := $aviso.exibirAte | default "" -}}
{{- if or $texto $de $ate -}}
{{- range $campo := keys $aviso -}}
{{- if not (has $campo (list "texto" "exibirDe" "exibirAte")) -}}
{{- fail (printf "uniplusWeb.avisoDoSistema.%s não existe: os campos são texto, exibirDe e exibirAte" $campo) -}}
{{- end -}}
{{- end -}}
{{- if not (and (kindIs "string" $texto) (trim (toString $texto)) (regexMatch "(?s)^.{1,500}$" (toString $texto))) -}}
{{- fail "uniplusWeb.avisoDoSistema.texto é obrigatório e tem no máximo 500 caracteres" -}}
{{- end -}}
{{- $formato := "2006-01-02T15:04:05Z07:00" -}}
{{- range $campo, $valor := dict "exibirDe" $de "exibirAte" $ate -}}
{{- if not (regexMatch "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])$" (toString $valor)) -}}
{{- fail (printf "uniplusWeb.avisoDoSistema.%s é obrigatório, com data, hora e fuso (ex.: 2026-12-27T07:00:00-03:00)" $campo) -}}
{{- end -}}
{{- if le (toDate $formato (toString $valor)).Unix 0 -}}
{{- fail (printf "uniplusWeb.avisoDoSistema.%s não é uma data válida: %s" $campo $valor) -}}
{{- end -}}
{{- end -}}
{{- if le (toDate $formato $ate).Unix (toDate $formato $de).Unix -}}
{{- fail "uniplusWeb.avisoDoSistema.exibirAte precisa ser depois de exibirDe" -}}
{{- end -}}
{{- if ne (toString .appCfg.recebeAvisoDoSistema) "false" -}}
{{- dict "texto" $texto "exibirDe" $de "exibirAte" $ate | toJson -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
