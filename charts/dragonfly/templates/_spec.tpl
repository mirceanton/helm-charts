{{- define "dragonfly.spec" -}}
{{- $v := .Values -}}
image: "{{ $v.image.repository }}:{{ $v.image.tag }}"
replicas: 1
env:
  - name: MAX_MEMORY
    valueFrom:
      resourceFieldRef:
        resource: limits.memory
        divisor: 1Mi
# The order matches the kustomize component this chart replaces: a reordered list restarts the pod.
args:
  - "--bind=::"
  - "--admin_bind=::"
  - --maxmemory=$(MAX_MEMORY)Mi
  - --dbnum={{ $v.dbnum }}
  {{- if $v.snapshot.enabled }}
  # A fixed name, so each snapshot replaces the last one instead of piling up on the PVC.
  - --dbfilename=dump
  {{- end }}
  - --proactor_threads={{ $v.proactorThreads }}
  {{- with $v.clusterMode }}
  - --cluster_mode={{ . }}
  {{- end }}
  {{- if $v.lockOnHashtags }}
  - --lock_on_hashtags
  {{- end }}
  - --version_check=false
  {{- if $v.allowUndeclaredLuaKeys }}
  - --default_lua_flags=allow-undeclared-keys
  {{- end }}
  {{- with $v.extraArgs }}
  {{- toYaml . | nindent 2 }}
  {{- end }}
{{- with $v.snapshot }}
{{- if .enabled }}
snapshot:
  {{- with .cron }}
  cron: {{ . | quote }}
  {{- end }}
  dir: /dragonfly/snapshots
  persistentVolumeClaimSpec:
    accessModes: [ReadWriteOnce]
    {{- with .storageClass }}
    storageClassName: {{ . }}
    {{- end }}
    resources:
      requests:
        storage: {{ .size | quote }}
{{- end }}
{{- end }}
resources: {{- toYaml $v.resources | nindent 2 }}
{{- end -}}
