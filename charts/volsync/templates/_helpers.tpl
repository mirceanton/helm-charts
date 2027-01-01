{{/* Base name. It is also the restic repository path, so refuse to guess it from a `<app>-volsync` release name. */}}
{{- define "volsync.name" -}}
{{- if and (not .Values.nameOverride) (hasSuffix "-volsync" .Release.Name) -}}
{{- fail (printf "release %q needs nameOverride: %s (or another explicit name): it names the resources and the restic repository path" .Release.Name (trimSuffix "-volsync" .Release.Name)) -}}
{{- end -}}
{{- default .Release.Name .Values.nameOverride -}}
{{- end -}}

{{- define "volsync.pvcName" -}}{{ default (include "volsync.name" .) .Values.pvc.name }}{{- end -}}

{{/* Deterministic staggered cron: hash(seed) -> minute + hour offset, expanded over `every` */}}
{{- define "volsync.schedule" -}}
{{- if .Values.backup.schedule -}}
{{- .Values.backup.schedule -}}
{{- else -}}
{{- $every := .Values.backup.every | toString | trimSuffix "h" | int -}}
{{- if or (lt $every 1) (gt $every 24) (ne (mod 24 $every) 0) -}}{{- fail "backup.every must be a whole number of hours that divides 24 (1,2,3,4,6,8,12,24)" -}}{{- end -}}
{{- $seed := default (printf "%s/%s" .Release.Namespace (include "volsync.name" .)) .Values.backup.seed -}}
{{- $n := int (printf "%d" (print "0x" (substr 0 7 (sha256sum $seed)) | int64)) -}}
{{- $minute := mod $n 60 -}}
{{- $offset := mod (div $n 60) $every -}}
{{- $hours := list -}}
{{- range $i := until (div 24 $every | int) -}}{{- $hours = append $hours (add $offset (mul $i $every)) -}}{{- end -}}
{{- printf "%d %s * * *" $minute (join "," $hours) -}}
{{- end -}}
{{- end -}}

{{- define "volsync.moverSecurityContext" -}}
runAsUser: {{ int64 .Values.backup.mover.uid }}
runAsGroup: {{ int64 .Values.backup.mover.gid }}
fsGroup: {{ int64 .Values.backup.mover.gid }}
fsGroupChangePolicy: OnRootMismatch
{{- end -}}
