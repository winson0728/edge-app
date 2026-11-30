{{- define "relayfield.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "relayfield.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "relayfield.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{ include "relayfield.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: edge-ai
{{- end -}}

{{- define "relayfield.selectorLabels" -}}
app.kubernetes.io/name: {{ include "relayfield.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "relayfield.image" -}}
{{- printf "%s:%s" .Values.image.repository (default .Chart.AppVersion .Values.image.tag) -}}
{{- end -}}

{{- define "relayfield.accessSecretName" -}}
{{- default (printf "%s-access" (include "relayfield.fullname" .)) .Values.accessKey.existingSecret -}}
{{- end -}}

{{- define "relayfield.tlsSecretName" -}}
{{- if eq .Values.tls.mode "selfSigned" -}}
{{- printf "%s-tls" (include "relayfield.fullname" .) -}}
{{- else -}}
{{- .Values.tls.existingSecret -}}
{{- end -}}
{{- end -}}

{{/* 逗號分隔字串 → 去空白、去空項的 list */}}
{{- define "relayfield.splitList" -}}
{{- $out := list -}}
{{- range (splitList "," (. | default "")) -}}
{{- $v := trim . -}}
{{- if $v -}}{{- $out = append $out $v -}}{{- end -}}
{{- end -}}
{{- toJson $out -}}
{{- end -}}

{{/* RTC_ADDRESSES：有填就照填，否則用節點 status.hostIP（經 RELAYFIELD_NODE_IP 展開） */}}
{{- define "relayfield.rtcAddresses" -}}
{{- $list := include "relayfield.splitList" .Values.rtc.addresses | fromJsonArray -}}
{{- if $list -}}
{{- join "," $list -}}
{{- else -}}
$(RELAYFIELD_NODE_IP)
{{- end -}}
{{- end -}}

{{/* 某個 volume（data／maps）的 volumeSource */}}
{{- define "relayfield.volumeSource" -}}
{{- $root := index . 0 -}}{{- $key := index . 1 -}}{{- $v := index . 2 -}}
{{- if eq $v.type "hostPath" -}}
hostPath:
  path: {{ $v.hostPath.path | quote }}
  type: {{ $v.hostPath.type }}
{{- else if eq $v.type "pvc" -}}
persistentVolumeClaim:
  claimName: {{ $v.pvc.existingClaim | default (printf "%s-%s" (include "relayfield.fullname" $root) $key) }}
{{- else -}}
emptyDir: {}
{{- end -}}
{{- end -}}
