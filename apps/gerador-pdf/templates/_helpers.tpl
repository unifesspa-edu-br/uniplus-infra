{{- define "geradorPdf.fullname" -}}
{{- printf "%s-gerador-pdf" .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- define "geradorPdf.serviceAccountName" -}}
{{- if .Values.geradorPdf.serviceAccount.create -}}
{{- default (include "geradorPdf.fullname" .) .Values.geradorPdf.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.geradorPdf.serviceAccount.name -}}
{{- end -}}
{{- end -}}
{{- define "geradorPdf.labels" -}}
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
app.kubernetes.io/name: gerador-pdf
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}
{{- define "geradorPdf.selectorLabels" -}}
app.kubernetes.io/name: gerador-pdf
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}
