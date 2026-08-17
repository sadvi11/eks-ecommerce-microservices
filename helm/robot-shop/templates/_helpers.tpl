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
Pod-level security context.

runAsNonRoot is the control that matters most: it decides whether a container
escape lands as root on the node or as uid 10001.

It is NOT applied blindly. Several upstream robot-shop images are built to run
as root - rs-web's entrypoint lives in /root and is unreadable to any other
uid - and forcing non-root on them produces a CrashLoopBackOff whose message
("permission denied" on the entrypoint) does not obviously point at the pod
security context.

So the exception is explicit, per service, in values.yaml, and CI asserts the
exception list stays small and enumerated. The honest position is "12 of 13
workloads run as non-root and here is exactly which one does not and why",
not a blanket claim that is quietly false, and not silently dropping the
control everywhere because some images need it.

The real fix is rebuilding the images to run as non-root. That is upstream
work, and it is listed in the README's limits rather than pretended away.
*/}}
{{- define "robotshop.podSecurityContext" -}}
{{- if .cfg.runAsRoot }}
# Exception: this image requires uid 0. See values.yaml for the reason.
runAsNonRoot: false
runAsUser: 0
{{- else }}
runAsNonRoot: {{ .root.Values.global.securityContext.runAsNonRoot }}
runAsUser: {{ .root.Values.global.securityContext.runAsUser }}
{{- end }}
seccompProfile:
  {{- toYaml .root.Values.global.securityContext.seccompProfile | nindent 2 }}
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
