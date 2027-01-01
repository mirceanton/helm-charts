{{- define "postgres.name" -}}{{ default .Release.Name .Values.nameOverride }}{{- end -}}

{{- define "postgres.cluster" -}}{{ include "postgres.name" . }}-postgres{{- end -}}

{{- define "postgres.archiveServer" -}}{{ default (include "postgres.cluster" .) .Values.backup.serverName }}{{- end -}}

{{- define "postgres.recoveryServer" -}}{{ default (include "postgres.cluster" .) .Values.bootstrap.recovery.serverName }}{{- end -}}

{{/* `helm lint` turns fail and required into log lines, so the chart lints with its defaults but can't be installed with them. */}}
{{- define "postgres.validate" -}}
{{- $_ := required "image.tag is required: set the PostgreSQL version of this cluster, like 18.7-minimal-trixie" .Values.image.tag -}}
{{- if and (eq .Values.bootstrap.mode "recovery") (not .Values.backup.enabled) -}}
{{- fail "bootstrap.mode=recovery needs backup.enabled=true. For a cluster without backups, set bootstrap.mode=initdb" -}}
{{- end -}}
{{- if and .Values.backup.enabled (not .Values.backup.endpointURL) (not .Values.backup.externalSecret.properties.endpoint) -}}
{{- fail "no S3 endpoint: set backup.endpointURL or backup.externalSecret.properties.endpoint" -}}
{{- end -}}
{{- end -}}

{{/*
In recovery mode the operator no longer checks that the archive is empty. If it has just refused to archive into another
cluster's backups, that switch would make it write over them, so stop here. Without cluster access, lookup finds nothing.
*/}}
{{- define "postgres.validateSwitchToRecovery" -}}
{{- $live := lookup "postgresql.cnpg.io/v1" "Cluster" .Release.Namespace (include "postgres.cluster" .) -}}
{{- if and (eq .Values.bootstrap.mode "recovery") (hasKey (dig "spec" "bootstrap" dict $live) "initdb") -}}
{{- $archiving := false -}}
{{- range dig "status" "conditions" list $live -}}
{{- if and (eq .type "ContinuousArchiving") (eq .status "True") -}}{{- $archiving = true -}}{{- end -}}
{{- end -}}
{{- if not $archiving -}}
{{- fail (printf "refusing to switch %s to bootstrap.mode=recovery: its WAL archiving isn't working. If its logs say \"Expected empty archive\", %s already holds the backups of another cluster" (include "postgres.cluster" .) (include "postgres.archiveServer" .)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
