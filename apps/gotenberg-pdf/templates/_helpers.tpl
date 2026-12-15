{{- define "gotenbergPdf.fullname" -}}
{{- printf "%s-gotenberg-pdf" .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- define "gotenbergPdf.serviceAccountName" -}}
{{- if .Values.gotenbergPdf.serviceAccount.create -}}
{{- default (include "gotenbergPdf.fullname" .) .Values.gotenbergPdf.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.gotenbergPdf.serviceAccount.name -}}
{{- end -}}
{{- end -}}
{{- define "gotenbergPdf.labels" -}}
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
app.kubernetes.io/name: gotenberg-pdf
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}
{{- define "gotenbergPdf.selectorLabels" -}}
app.kubernetes.io/name: gotenberg-pdf
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}
