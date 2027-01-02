{{- define "keycloak-client.name" -}}{{ default .Release.Name .Values.nameOverride }}{{- end -}}

{{- define "keycloak-client.clientId" -}}{{ default (include "keycloak-client.name" .) .Values.client.id }}{{- end -}}

{{- define "keycloak-client.secretName" -}}
{{ default (printf "%s-oidc-secret" (include "keycloak-client.name" .)) .Values.client.secret.name }}
{{- end -}}

{{- define "keycloak-client.origin" -}}
https://{{ default (printf "%s.%s" (include "keycloak-client.name" .) .Values.app.domain) .Values.app.host }}
{{- end -}}

{{/* Public URL of the app, without a trailing slash */}}
{{- define "keycloak-client.url" -}}{{ include "keycloak-client.origin" . }}{{ .Values.app.path }}{{- end -}}

{{- define "keycloak-client.gatewayRedirectUrl" -}}
{{ default (printf "%s/oauth2/callback" (include "keycloak-client.url" .)) .Values.gateway.redirectUrl }}
{{- end -}}

{{/*
The KeycloakClient's spec.definition, as YAML. A null value leaves its field out, an empty one is derived.
`client.definition` is applied last: maps are merged one level deep, everything else is replaced.
*/}}
{{- define "keycloak-client.definition" -}}
{{- $name := include "keycloak-client.name" . -}}
{{- $url := include "keycloak-client.url" . -}}
{{- $c := .Values.client -}}
{{- $def := dict "protocol" "openid-connect" "publicClient" $c.public "standardFlowEnabled" $c.standardFlow "serviceAccountsEnabled" $c.serviceAccount -}}

{{- /* The password grant runs the direct grant flow, not the browser flow, so it would skip the login flow's role check. */ -}}
{{- $_ := set $def "directAccessGrantsEnabled" (ternary (not .Values.loginFlow.enabled) $c.directAccessGrants (kindIs "invalid" $c.directAccessGrants)) -}}

{{- if not (kindIs "invalid" $c.name) -}}{{- $_ := set $def "name" (default $name $c.name) -}}{{- end -}}
{{- if not (kindIs "invalid" $c.description) -}}{{- $_ := set $def "description" $c.description -}}{{- end -}}

{{- /* URLs are only derived for clients with a browser login. */ -}}
{{- $redirectUris := $c.redirectUris -}}
{{- $webOrigins := $c.webOrigins -}}
{{- $homeUrl := $c.homeUrl -}}
{{- if $c.standardFlow -}}
  {{- if and (not (kindIs "invalid" $homeUrl)) (not $homeUrl) -}}
    {{- $homeUrl = ternary (printf "%s/" $url) $url (ne .Values.app.path "") -}}
  {{- end -}}
  {{- if and (not (kindIs "invalid" $webOrigins)) (not $webOrigins) -}}
    {{- $webOrigins = list (include "keycloak-client.origin" .) -}}
  {{- end -}}
  {{- if and (not (kindIs "invalid" $redirectUris)) (not $redirectUris) -}}
    {{- if $c.redirectPaths -}}
      {{- $redirectUris = list -}}
      {{- range $c.redirectPaths -}}{{- $redirectUris = append $redirectUris (printf "%s%s" $url .) -}}{{- end -}}
    {{- else if .Values.gateway.enabled -}}
      {{- $redirectUris = list (include "keycloak-client.gatewayRedirectUrl" .) -}}
    {{- else -}}
      {{- $redirectUris = list (printf "%s/*" $url) -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- if $homeUrl -}}{{- $_ := set $def "baseUrl" $homeUrl -}}{{- end -}}
{{- if $redirectUris -}}{{- $_ := set $def "redirectUris" $redirectUris -}}{{- end -}}
{{- if $webOrigins -}}{{- $_ := set $def "webOrigins" $webOrigins -}}{{- end -}}

{{- /*
The operator has newer spec.defaultClientScopes/optionalClientScopes fields, and rejects a client where those differ from
the definition keys. Adopted clients still carry the definition keys, so moving has to wait until only Helm owns them.
*/ -}}
{{- if not (kindIs "invalid" $c.defaultScopes) -}}{{- $_ := set $def "defaultClientScopes" $c.defaultScopes -}}{{- end -}}
{{- if not (kindIs "invalid" $c.optionalScopes) -}}{{- $_ := set $def "optionalClientScopes" $c.optionalScopes -}}{{- end -}}

{{- $attributes := dict -}}
{{- if and $c.standardFlow (not (kindIs "invalid" .Values.dashboard.enabled)) -}}
  {{- $_ := set $attributes "dashboard.enabled" .Values.dashboard.enabled -}}
  {{- /* Keycloak doesn't store empty attributes, which the operator would see as drift on every reconcile. */ -}}
  {{- with .Values.dashboard.icon -}}{{- $_ := set $attributes "dashboard.icon" . -}}{{- end -}}
{{- end -}}
{{- $_ := set $def "attributes" $attributes -}}

{{- if .Values.loginFlow.enabled -}}
  {{- /* browserFlowAlias is the operator's own key: it resolves the alias to the flow's ID and sends that as `browser`.
  An alias in `browser` would reach Keycloak unresolved and fail the update. */ -}}
  {{- $_ := set $def "authenticationFlowBindingOverrides" (dict "browserFlowAlias" (printf "%s-browser" $name)) -}}
{{- end -}}

{{- range $key, $value := $c.definition -}}
  {{- if kindIs "invalid" $value -}}
    {{- $_ := unset $def $key -}}
  {{- else if and (kindIs "map" $value) (kindIs "map" (get $def $key)) -}}
    {{- range $k, $v := $value -}}{{- $_ := set (get $def $key) $k $v -}}{{- end -}}
  {{- else -}}
    {{- $_ := set $def $key $value -}}
  {{- end -}}
{{- end -}}

{{- /* Keycloak only accepts strings as attribute values. Helm reads numbers as floats, which print as 3.1536e+07 if large. */ -}}
{{- $strings := dict -}}
{{- range $k, $v := $def.attributes -}}
  {{- if kindIs "float64" $v -}}
    {{- $_ := set $strings $k (ternary ($v | int64 | toString) ($v | toString) (eq (floor $v) $v)) -}}
  {{- else if not (kindIs "invalid" $v) -}}
    {{- $_ := set $strings $k (toString $v) -}}
  {{- end -}}
{{- end -}}
{{- if $strings -}}{{- $_ := set $def "attributes" $strings -}}{{- else -}}{{- $_ := unset $def "attributes" -}}{{- end -}}

{{- toYaml $def -}}
{{- end -}}

{{/* Rejects combinations that would let everyone in, lock everyone out, or never become ready. */}}
{{- define "keycloak-client.validate" -}}
{{- $def := include "keycloak-client.definition" . | fromYaml -}}
{{- $clientId := include "keycloak-client.clientId" . -}}
{{- $gw := .Values.gateway -}}

{{- range $key, $instead := dict "clientId" "set client.id" "secret" "use client.secret" "protocolMappers" "create a KeycloakProtocolMapper" -}}
  {{- if hasKey $def $key -}}{{- fail (printf "client.definition.%s is not supported: %s instead" $key $instead) -}}{{- end -}}
{{- end -}}

{{- if and .Values.access.enabled (not .Values.access.group) (not .Values.access.users) -}}
  {{- fail "access.enabled requires access.group (a KeycloakGroup resource in this namespace) or access.users (KeycloakUser resources)" -}}
{{- end -}}

{{- if .Values.loginFlow.enabled -}}
  {{- if not .Values.access.enabled -}}
    {{- fail "loginFlow.enabled requires access.enabled: if the access role doesn't exist, Keycloak lets every user in" -}}
  {{- end -}}
  {{- if $def.directAccessGrantsEnabled -}}
    {{- fail "loginFlow.enabled requires direct access grants to be off: the password grant skips the login flow and its role check" -}}
  {{- end -}}
  {{- $overrides := default dict $def.authenticationFlowBindingOverrides -}}
  {{- if or (hasKey $overrides "browser") (ne (toString $overrides.browserFlowAlias) (printf "%s-browser" (include "keycloak-client.name" .))) -}}
    {{- fail "loginFlow.enabled sets the client's browser flow, so client.definition can't override it" -}}
  {{- end -}}
{{- end -}}

{{- if $gw.enabled -}}
  {{- if $def.publicClient -}}
    {{- fail "gateway.enabled requires a confidential client: Envoy Gateway needs a client secret" -}}
  {{- end -}}
  {{- if not $def.standardFlowEnabled -}}
    {{- fail "gateway.enabled requires client.standardFlow: the gateway logs in with the authorization code flow" -}}
  {{- end -}}
  {{- $callback := include "keycloak-client.gatewayRedirectUrl" . -}}
  {{- $covered := false -}}
  {{- range $def.redirectUris -}}
    {{- if or (eq . $callback) (and (hasSuffix "*" .) (hasPrefix (trimSuffix "*" .) $callback)) -}}{{- $covered = true -}}{{- end -}}
  {{- end -}}
  {{- if not $covered -}}
    {{- fail (printf "the client's redirect URIs don't allow the gateway's redirect URL %s: add it to client.redirectPaths or client.redirectUris" $callback) -}}
  {{- end -}}
  {{- if $gw.requireRole -}}
    {{- if not .Values.access.enabled -}}
      {{- fail "gateway.requireRole requires access.enabled: without the access role every user gets a 403. Set gateway.requireRole to false to only require a login" -}}
    {{- end -}}
    {{- if contains "." $clientId -}}
      {{- fail (printf "gateway.requireRole doesn't work with the dot in client ID %q: Envoy Gateway splits the claim path on dots, so every user would get a 403" $clientId) -}}
    {{- end -}}
    {{- if and (hasKey $def "defaultClientScopes") (not (has "roles" $def.defaultClientScopes)) (not (has "roles" $gw.scopes)) -}}
      {{- fail "gateway.requireRole requires the roles scope, in client.defaultScopes or gateway.scopes: it adds the claim that is checked" -}}
    {{- end -}}
  {{- end -}}
{{- end -}}

{{- if and .Values.serviceAccountRoles (not $def.serviceAccountsEnabled) -}}
  {{- fail "serviceAccountRoles requires client.serviceAccount" -}}
{{- end -}}
{{- end -}}
