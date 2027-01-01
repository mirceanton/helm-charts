# dragonfly

![Version: 0.1.0](https://img.shields.io/badge/Version-0.1.0-informational?style=flat-square)

A Dragonfly instance for one app, with optional snapshots to a PVC and a PodMonitor scoped to that instance.

## Overview

For one app, this chart renders a `Dragonfly` instance called `<base name>-dragonfly` (also its Service, on port 6379) and, unless disabled, a `PodMonitor` that selects only that instance.

It assumes the [Dragonfly operator](https://github.com/dragonflydb/dragonfly-operator) is installed (checked against v1.9.0), and the Prometheus Operator CRDs when `podMonitor.enabled` is set.

### Persistence

With `snapshot.enabled` (the default), Dragonfly writes snapshots to a PVC on the `snapshot.cron` schedule and on shutdown, and loads them on start. Turn it off for pure caches.

The PVC settings end up in a StatefulSet's `volumeClaimTemplates`, which are immutable. The operator does not apply changes to them on a live instance; it only emits an `ImmutableField` warning event.

- Changing `snapshot.storageClass` or turning `snapshot.enabled` on requires deleting and recreating the instance. Its PVC, `df-<instance>-0`, outlives it and is picked up again by a new instance with the same name, so delete that too when its settings have to change.
- To grow the volume, expand the PVC itself (if the StorageClass allows it) and set `snapshot.size` to match.
- Keep the live values when moving an existing instance to this chart.

### Flags

Always set: `--bind=::` and `--admin_bind=::` (listen on IPv4 and IPv6), `--maxmemory` (from the memory limit) and `--version_check=false` (no daily update check or usage report). `dbnum`, `proactorThreads`, `clusterMode`, `lockOnHashtags` and `allowUndeclaredLuaKeys` change how clients see the store, so they are values. Everything else goes in `extraArgs`.

## Using with FluxCD

```yaml
---
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: ratelimit-dragonfly
spec:
  interval: 1h
  chart:
    kind: OCIRepository
    spec:
      url: oci://ghcr.io/mirceanton/helm-charts/dragonfly
      ref:
        tag: 0.1.0
  values:
    nameOverride: ratelimit
    resources:
      requests:
        cpu: 10m
        memory: 128Mi
      limits:
        memory: 256Mi
    snapshot:
      size: 128Mi
```

The inline `chart.kind: OCIRepository` form needs Flux v2.10 or newer. On older versions, use `chartRef` pointing to a separate `OCIRepository`.

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| allowUndeclaredLuaKeys | bool | `true` | Let Lua scripts touch keys they did not declare (`--default_lua_flags=allow-undeclared-keys`). Needed by BullMQ and similar; such scripts lock the whole store while they run, so turn it off for apps that don't need it. |
| clusterMode | string | `"emulated"` | Cluster mode: `emulated` (single node that answers cluster commands), `yes`, or empty for none. |
| dbnum | int | `1` | Number of logical databases. Dragonfly's own default is 16. |
| extraArgs | list | `[]` | Extra Dragonfly flags, as `--flag=value`. Added after the chart's own flags. |
| extraSpec | object | `{}` | Escape hatch, merged over the rendered [Dragonfly spec](https://github.com/dragonflydb/dragonfly-operator/blob/v1.9.0/api/v1alpha1/dragonfly_types.go). Maps are merged, lists (such as `args`) are replaced. |
| image | object | `{"repository":"ghcr.io/dragonflydb/dragonfly","tag":"v2.2.3@sha256:1f5c74618ca66f2ea4fe132ea3e4921ca704ac21b85f917cb5488924b948bafc"}` | Dragonfly image. Set it per app to upgrade that app on its own. |
| image.repository | string | `"ghcr.io/dragonflydb/dragonfly"` | Image repository. |
| image.tag | string | `"v2.2.3@sha256:1f5c74618ca66f2ea4fe132ea3e4921ca704ac21b85f917cb5488924b948bafc"` | Image tag, with the digest appended (`<tag>@sha256:<digest>`) to pin it. |
| lockOnHashtags | bool | `true` | Lock per `{hashtag}` instead of per key (`--lock_on_hashtags`). Wanted by BullMQ-style apps that hashtag their queues. |
| nameOverride | string | `""` | Base name; the instance, its Service and the PodMonitor are called `<base name>-dragonfly`. Defaults to the release name. |
| podMonitor | object | `{"enabled":true}` | Prometheus metrics. |
| podMonitor.enabled | bool | `true` | Create a PodMonitor for this instance. If NetworkPolicies apply, allow the scraper to reach port 9999. |
| proactorThreads | int | `1` | Number of proactor (worker) threads. Each one needs 256Mi of `resources.limits.memory`. |
| resources | object | `{"limits":{"memory":"512Mi"},"requests":{"cpu":"20m","memory":"96Mi"}}` | Container resources. `limits.memory` is required: `--maxmemory` is derived from it, and Dragonfly refuses to start below 256Mi per proactor thread. |
| resources.limits | object | `{"memory":"512Mi"}` | Resource limits. |
| resources.requests | object | `{"cpu":"20m","memory":"96Mi"}` | Resource requests. |
| snapshot | object | `{"cron":"0 */2 * * *","enabled":true,"size":"512Mi","storageClass":"openebs-zfs-cache"}` | Snapshots to a PVC, loaded again on start. Disable them for pure caches. |
| snapshot.cron | string | `"0 */2 * * *"` | Snapshot schedule (5-field cron). Empty means only on shutdown. |
| snapshot.enabled | bool | `true` | Persist the data. When disabled there is no PVC and a restart starts empty. |
| snapshot.size | string | `"512Mi"` | Size of the snapshot PVC, independent of the memory limit. Not applied to a live instance. |
| snapshot.storageClass | string | `"openebs-zfs-cache"` | StorageClass of the snapshot PVC. Empty uses the cluster default. Not applied to a live instance. |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.16.1](https://github.com/norwoodj/helm-docs/releases/v1.16.1)
