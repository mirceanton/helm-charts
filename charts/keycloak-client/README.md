# keycloak-client

![Version: 0.3.0](https://img.shields.io/badge/Version-0.3.0-informational?style=flat-square)

An app's Keycloak client, with optional role-based access control, login-time enforcement and an Envoy Gateway login in front of the app.

## Overview

One release covers one Keycloak client. It consists of layers, of which only the first is always there:

| Layer          | Enabled by            | Resources                                       | Effect                                                 |
|----------------|-----------------------|-------------------------------------------------|--------------------------------------------------------|
| Client         | always                | `KeycloakClient`                                | The client and its Secret                              |
| Access role    | `access.enabled`      | `KeycloakRole`, `KeycloakRoleMapping`           | Grants the client role `access` to a group or users    |
| Login flow     | `loginFlow.enabled`   | `KeycloakAuthenticationFlow`                    | Keycloak denies the login without the role             |
| Gateway        | `gateway.enabled`     | `Backend`, `BackendTLSPolicy`, `SecurityPolicy` | Login before a request reaches the app, and role check |
| Machine access | `serviceAccountRoles` | `KeycloakRoleMapping`                           | Grants existing roles to the client's service account  |

It needs the [Hostzero Keycloak operator](https://github.com/Hostzero-GmbH/keycloak-operator), and [Envoy Gateway](https://gateway.envoyproxy.io/) for the gateway layer. The `KeycloakGroup` isn't part of the chart, because the apps in a namespace share it.

### Names

The release usually sits next to the app's own release, so it needs another name, such as `<app>-keycloak`. Set `nameOverride` to the app's name to get `<app>`, `<app>-oidc-secret`, `<app>-access` and so on.

### Access role

- Users hold the role through the group, or directly if they are listed in `access.users`. Without the login flow or the gateway's role check, nothing checks the role.
- The mappings for `access.users` are created next to the `KeycloakUser` resources, in `access.usersNamespace`. Whoever installs the chart needs permissions there.
- Removing a user from the group or from `access.users` doesn't end existing app sessions.
- Keycloak lets everyone in if the role in the login flow doesn't exist, so the flow can't be enabled without the role. On a first install there can be a short time in which the client exists and the role doesn't.
- The gateway's role check doesn't work for a client ID with a dot, because Envoy Gateway splits the claim path on dots. The chart rejects that. The login flow supports it.
- Disabling the login flow later doesn't unbind it: the operator leaves fields alone that are no longer set. Remove the client's browser flow override in Keycloak too.

## Using with FluxCD

An app with a path prefix on a shared hostname, a login at the gateway and both role checks:

```yaml
---
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: wordcraft-keycloak
spec:
  interval: 1h
  chartRef:
    kind: OCIRepository
    name: keycloak-client
  values:
    nameOverride: wordcraft
    app:
      host: office.home.mirceanton.com
      path: /word
    client:
      name: WordCraft
      description: Document Editor
    access:
      enabled: true
      group: office
    loginFlow:
      enabled: true
    gateway:
      enabled: true
```

A machine client with an existing Secret:

```yaml
nameOverride: my-app-agentgateway
client:
  standardFlow: false
  directAccessGrants: false
  defaultScopes: [roles, agentgateway-audience]
  secret:
    create: false
  definition:
    attributes:
      access.token.lifespan: 86400
serviceAccountRoles:
  - role: mcp.github
  - role: model.qwen3.8-flash
    clientId: agentgateway
    name: qwen3-8-flash
```

### Taking over existing resources

Deleting one of the Keycloak resources also deletes its counterpart in Keycloak, including the client and its secret. When moving resources from a Flux `Kustomization` to this chart:

1. Annotate them with `kustomize.toolkit.fluxcd.io/prune: disabled` and let Flux apply that.
2. Replace them with the `HelmRelease`, whose render should match them. Flux takes ownership of existing resources by default. Without Flux, use `helm install --take-ownership`.

Don't let a failed first install uninstall the release (`install.remediation` or `--rollback-on-failure`), since that deletes the resources it took over.

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| access | object | `{"enabled":false,"group":"","users":[],"usersNamespace":"security-system"}` | The client role `access`, granted to a group, to single users, or both. On its own it enforces nothing, see `loginFlow` and `gateway`. |
| access.enabled | bool | `false` | Create the role and its mappings. Requires a `group` or `users`. |
| access.group | string | `""` | Name of an existing `KeycloakGroup` resource in the same namespace. |
| access.users | list | `[]` | Names of existing `KeycloakUser` resources to grant the role to directly, without a group. |
| access.usersNamespace | string | `"security-system"` | Namespace of the `KeycloakUser` resources. The mappings are created there, because they can only refer to users in their own namespace. |
| app | object | `{"domain":"home.mirceanton.com","host":"","path":""}` | Where the app is reachable. The home URL, redirect URIs, web origins and gateway URLs are derived from this. |
| app.domain | string | `"home.mirceanton.com"` | Domain of the default hostname. |
| app.host | string | `""` | Hostname, without a scheme. Defaults to `<name>.<app.domain>`. |
| app.path | string | `""` | Path prefix for apps that share a hostname, such as `/word`. The app's route must match it. |
| client | object | `{"defaultScopes":["profile","email","roles","web-origins","acr","groups"],"definition":{},"description":"Operator Managed","directAccessGrants":null,"homeUrl":"","id":"","name":"","optionalScopes":null,"public":false,"redirectPaths":[],"redirectUris":[],"secret":{"create":true,"name":""},"serviceAccount":true,"standardFlow":true,"webOrigins":[]}` | The client itself. Where noted, `null` leaves a field out, so that the operator doesn't manage it. |
| client.defaultScopes | list | `["profile","email","roles","web-origins","acr","groups"]` | Exact list of default client scopes, which must exist in the realm; `null` leaves the assignments alone. |
| client.definition | object | `{}` | Any other field of Keycloak's ClientRepresentation, merged into `spec.definition` last. `null` removes a field. Attribute values may be numbers or booleans, they are rendered as strings. |
| client.description | string | `"Operator Managed"` | Description; `null` leaves it out. |
| client.directAccessGrants | bool | `nil` | Allow the password grant. Defaults to `true`, or `false` with `loginFlow.enabled`, which it would bypass. |
| client.homeUrl | string | `""` | Home URL. Defaults to the app's URL; `null` leaves it out. |
| client.id | string | `""` | Client ID. Defaults to the resource name. Immutable once created. |
| client.name | string | `""` | Display name. Defaults to the resource name; `null` leaves it out. |
| client.optionalScopes | list | `nil` | Exact list of optional client scopes, where `[]` removes all; `null` leaves the assignments alone. |
| client.public | bool | `false` | Public client, without a client secret. |
| client.redirectPaths | list | `[]` | Redirect URIs as paths below the app's URL, such as `/auth/callback`. Defaults to the gateway's callback if the gateway is enabled, otherwise to `/*`. An app with its own login behind the gateway needs its own callback too, or `/*`. |
| client.redirectUris | list | `[]` | Full redirect URIs, replacing the ones from `redirectPaths`; `null` leaves them out. |
| client.secret | object | `{"create":true,"name":""}` | Secret with the keys `client-id` and `client-secret`. Not used for public clients. |
| client.secret.create | bool | `true` | Let the operator create the Secret if it doesn't exist. Disable it to require an existing one. |
| client.secret.name | string | `""` | Secret name. Defaults to `<name>-oidc-secret`. |
| client.serviceAccount | bool | `true` | Create a service account (client credentials grant). |
| client.standardFlow | bool | `true` | Allow browser logins (authorization code flow). If disabled, no URLs or dashboard attributes are derived. |
| client.webOrigins | list | `[]` | Web origins (CORS). Defaults to the app's origin; `null` leaves them out. |
| dashboard | object | `{"enabled":false,"icon":""}` | Client attributes for the app dashboard. |
| dashboard.enabled | bool | `false` | Show the app on the dashboard; `null` leaves the attributes out. |
| dashboard.icon | string | `""` | Icon URL. |
| gateway | object | `{"claimToHeaders":[],"enabled":false,"logoutPath":"","redirectUrl":"","refreshTokenTTL":"","requireRole":true,"route":{"name":"","sectionName":""},"scopes":[],"tlsPolicyName":""}` | Login at the gateway: an Envoy Gateway SecurityPolicy on the app's HTTPRoute. |
| gateway.claimToHeaders | list | `[]` | Access token claims to pass to the app as headers, as a list of `header` and `claim`. |
| gateway.enabled | bool | `false` | Create the Backend, BackendTLSPolicy and SecurityPolicy. |
| gateway.logoutPath | string | `""` | Logout path. Defaults to `<app.path>/oauth2/logout`. |
| gateway.redirectUrl | string | `""` | Callback URL. Defaults to `<app URL>/oauth2/callback`. |
| gateway.refreshTokenTTL | string | `""` | How long a login lasts without a refresh, such as `720h`, if Keycloak's refresh token doesn't carry an expiry, as with `offline_access`. Envoy Gateway defaults to 7 days. |
| gateway.requireRole | bool | `true` | Also require the access role, which needs `access.enabled`. If disabled, any user who can log in gets through. |
| gateway.route | object | `{"name":"","sectionName":""}` | The HTTPRoute to protect. |
| gateway.route.name | string | `""` | HTTPRoute name. Defaults to the resource name. |
| gateway.route.sectionName | string | `""` | Only protect the route rule with this name. |
| gateway.scopes | list | `[]` | Scopes to request. Envoy Gateway only requests `openid` by default. |
| gateway.tlsPolicyName | string | `""` | BackendTLSPolicy name. Defaults to `<name>-keycloak-tls`. |
| keycloak | object | `{"clusterRealm":"homelab-utils","host":"","realm":"Homelab","url":"https://auth.home.mirceanton.com"}` | The Keycloak server and realm. |
| keycloak.clusterRealm | string | `"homelab-utils"` | Name of the `ClusterKeycloakRealm` resource. |
| keycloak.host | string | `""` | Hostname the gateway connects to, also used to verify its certificate. Defaults to the one in `keycloak.url`. |
| keycloak.realm | string | `"Homelab"` | Name of the realm in Keycloak, used in the issuer URL. |
| keycloak.url | string | `"https://auth.home.mirceanton.com"` | Public base URL of Keycloak. The issuer is `<url>/realms/<realm>`. |
| loginFlow | object | `{"enabled":false}` | Enforcement in Keycloak: a browser flow that denies the login itself without the access role. |
| loginFlow.enabled | bool | `false` | Create the flow and bind it to the client. Requires `access.enabled`. |
| nameOverride | string | `""` | Base name of all rendered resources, and the default client ID. Defaults to the release name. |
| serviceAccountRoles | list | `[]` | Existing roles to grant to the client's service account: a realm role, or a client role if `clientId` is set. The resource is called `<name>-<role>` with other characters replaced by `-`; `name` replaces the `<role>` part. |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)
