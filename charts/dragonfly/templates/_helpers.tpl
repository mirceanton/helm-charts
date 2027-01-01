{{- define "dragonfly.name" -}}
{{- $name := printf "%s-dragonfly" (default .Release.Name .Values.nameOverride) -}}
{{- /* The operator names the StatefulSet after the instance, and its revision label adds 11 characters to that. */ -}}
{{- if gt (len $name) 52 -}}{{- fail (printf "the resulting name %q is longer than 52 characters; set a shorter nameOverride" $name) -}}{{- end -}}
{{- $name -}}
{{- end -}}

{{/* Kubernetes memory quantity -> bytes */}}
{{- define "dragonfly.bytes" -}}
{{- $q := . | toString -}}
{{- if not (regexMatch "^[0-9]+(\\.[0-9]+)?(Ki|Mi|Gi|Ti|k|M|G|T)?$" $q) -}}{{- fail (printf "resources.limits.memory: %q is not a memory quantity such as 512Mi or 1Gi" $q) -}}{{- end -}}
{{- $units := dict "" 1 "k" 1000 "M" 1000000 "G" 1000000000 "T" 1000000000000 "Ki" 1024 "Mi" 1048576 "Gi" 1073741824 "Ti" 1099511627776 -}}
{{- mulf (regexFind "^[0-9.]+" $q | float64) (get $units (regexFind "[A-Za-z]+$" $q)) | int64 -}}
{{- end -}}
