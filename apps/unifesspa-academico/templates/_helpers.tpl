{{/* Fullname com truncate DNS-1123. */}}
{{- define "unifesspaAcademico.fullname" -}}
{{- if .Values.unifesspaAcademico.fullnameOverride -}}
{{- .Values.unifesspaAcademico.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.unifesspaAcademico.nameOverride -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "unifesspaAcademico.selectorLabels" -}}
app.kubernetes.io/name: {{ default .Chart.Name .Values.unifesspaAcademico.nameOverride }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "unifesspaAcademico.labels" -}}
{{ include "unifesspaAcademico.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end -}}
{{- end -}}

{{- define "unifesspaAcademico.serviceAccountName" -}}
{{- if .Values.unifesspaAcademico.serviceAccount.create -}}
{{- default (printf "%s-sa" (include "unifesspaAcademico.fullname" .)) .Values.unifesspaAcademico.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.unifesspaAcademico.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "unifesspaAcademico.bancosSecretName" -}}
{{ include "unifesspaAcademico.fullname" . }}-bancos-leitura
{{- end -}}

{{- define "unifesspaAcademico.bancosEscritaSecretName" -}}
{{ include "unifesspaAcademico.fullname" . }}-bancos-escrita
{{- end -}}

{{- define "unifesspaAcademico.harborSecretName" -}}
{{ include "unifesspaAcademico.fullname" . }}-harbor-leitura
{{- end -}}

{{/*
  Referência da imagem. Com image.digest, a imagem é puxada pelo digest e a tag
  só identifica a versão. O digest precisa ser sha256 completo.
*/}}
{{- define "unifesspaAcademico.imagem" -}}
{{- $img := .Values.unifesspaAcademico.image -}}
{{- $ref := printf "%s/%s:%s" $img.registry $img.repository $img.tag -}}
{{- $digest := $img.digest -}}
{{- if not (or (kindIs "invalid" $digest) (eq (toString $digest) "")) -}}
{{- if not (and (kindIs "string" $digest) (regexMatch "^sha256:[0-9a-f]{64}$" $digest)) -}}
{{- fail (printf "unifesspaAcademico.image.digest=%q não é um digest sha256 completo" (toString $digest)) -}}
{{- end -}}
{{- $ref = printf "%s@%s" $ref $digest -}}
{{- end -}}
{{- $ref -}}
{{- end -}}
