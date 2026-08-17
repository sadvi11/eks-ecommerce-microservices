{{/*
Shared helpers. Every workload in this chart goes through these, so a change
to labelling or security posture is made once and applies to all thirteen.
*/}}

{{- define "robotshop.labels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .cfg.tier | default "application" }}
app.kubernetes.io/part-of: robot-shop
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
{{- end -}}

{{- define "robotshop.selectorLabels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end -}}

{{/*
Image reference. imageOverride exists for the two components that come from
upstream vendors (redis, rabbitmq) rather than the robotshop registry.
*/}}
{{- define "robotshop.image" -}}
{{- if .cfg.imageOverride -}}
{{ .cfg.imageOverride }}
{{- else -}}
{{ .root.Values.global.registry }}/{{ .cfg.image }}:{{ .root.Values.global.tag }}
{{- end -}}
{{- end -}}

{{/*
Pod-level security context, applied to every workload.

runAsNonRoot is the one that matters most: it is the difference between a
container escape landing as root on the node and landing as uid 10001.
*/}}
{{- define "robotshop.podSecurityContext" -}}
runAsNonRoot: {{ .Values.global.securityContext.runAsNonRoot }}
runAsUser: {{ .Values.global.securityContext.runAsUser }}
seccompProfile:
  {{- toYaml .Values.global.securityContext.seccompProfile | nindent 2 }}
{{- end -}}

{{- define "robotshop.containerSecurityContext" -}}
allowPrivilegeEscalation: {{ .root.Values.global.securityContext.allowPrivilegeEscalation }}
capabilities:
  {{- toYaml .root.Values.global.securityContext.capabilities | nindent 2 }}
readOnlyRootFilesystem: {{ .cfg.readOnlyRootFilesystem | default false }}
{{- end -}}

{{/*
Environment wiring. Each service is told where its dependencies live using
the in-cluster DNS name, so nothing is hardcoded to an IP and the topology
in values.yaml is the single source of truth for who talks to whom.
*/}}
{{- define "robotshop.env" -}}
{{- range .cfg.dependsOn }}
{{- if eq . "mongodb" }}
- name: MONGO_URL
  value: "mongodb://mongodb:27017/"
{{- else if eq . "mysql" }}
- name: DB_HOST
  value: "mysql"
{{- else if eq . "redis" }}
- name: REDIS_HOST
  value: "redis"
{{- else if eq . "rabbitmq" }}
- name: AMQP_HOST
  value: "rabbitmq"
{{- else }}
- name: {{ . | upper }}_HOST
  value: {{ . | quote }}
{{- end }}
{{- end }}
- name: INSTANA_AGENT_HOST
  valueFrom:
    fieldRef:
      fieldPath: status.hostIP
{{- end -}}
