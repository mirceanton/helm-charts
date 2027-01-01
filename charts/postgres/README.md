# postgres

![Version: 0.1.0](https://img.shields.io/badge/Version-0.1.0-informational?style=flat-square)

A CloudNativePG PostgreSQL cluster for one app, backed up to and recovered from S3 with the Barman Cloud plugin.

## Overview

For an app called `<name>`, this chart renders:

- a `Cluster` called `<name>-postgres`, so apps connect to `<name>-postgres-rw` with the credentials from the `<name>-postgres-app` Secret
- a `Database` called `<name>`, which manages the database's extensions
- with `backup.enabled`, an `ObjectStore`, a `ScheduledBackup` and an `ExternalSecret` with the S3 credentials

It needs the [CloudNativePG](https://cloudnative-pg.io/) operator. Backups also need the [Barman Cloud plugin](https://cloudnative-pg.io/plugin-barman-cloud/) and [External Secrets](https://external-secrets.io/).

`image.tag` is required. Without it, rendering and installing fail; only `helm lint` passes.

## Using with FluxCD

The release sits next to the app's own `HelmRelease`, so call it `<app>-postgres` and set `nameOverride` to the app's name:

```yaml
---
apiVersion: source.toolkit.fluxcd.io/v1
kind: OCIRepository
metadata:
  name: miniflux-postgres
spec:
  interval: 1h
  url: oci://ghcr.io/mirceanton/helm-charts/postgres
  ref:
    tag: 0.1.0
---
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: miniflux-postgres
spec:
  interval: 1h
  chartRef:
    kind: OCIRepository
    name: miniflux-postgres
  values:
    nameOverride: miniflux
    image:
      repository: ghcr.io/cloudnative-pg/postgresql
      tag: 18.7-minimal-trixie
```

Extensions need their image in the cluster and an entry in the database:

```yaml
postgresql:
  extensions:
    - name: pgvector
      image:
        # renovate: datasource=docker
        reference: ghcr.io/cloudnative-pg/pgvector:0.8.7-18-trixie
database:
  extensions:
    - name: vector
```

Backblaze B2, with the endpoint set here instead of in the 1Password item:

```yaml
backup:
  bucket: my-bucket
  endpointURL: https://s3.eu-central-003.backblazeb2.com
  sidecar:
    env:
      # B2 rejects the default checksums of recent AWS SDKs
      - { name: AWS_REQUEST_CHECKSUM_CALCULATION, value: when_required }
      - { name: AWS_RESPONSE_CHECKSUM_VALIDATION, value: when_required }
  externalSecret:
    itemKey: Backblaze - CNPG Backups
    properties:
      endpoint: ""
```

## First deploy of a new app

By default, a cluster is created by recovering its latest backup, and that fails if there is none. For a new app:

1. Deploy with `bootstrap.mode: initdb`. This creates an empty database and takes a base backup right away.
2. Wait until WAL archiving works and that backup has completed:

   ```sh
   kubectl wait --for=condition=ContinuousArchiving cluster/<name>-postgres
   kubectl get backups.postgresql.cnpg.io
   ```

3. Remove `bootstrap.mode`, which puts it back to `recovery`. This changes nothing on the running cluster: the operator reads `bootstrap` only when it creates one.

**If the bucket already holds WAL for this server name**, the cluster still starts, becomes `Ready` and accepts connections, with an empty database. Only archiving fails: the `ContinuousArchiving` condition is `False`, the logs say `Expected empty archive`, and the WAL volume slowly fills up. The existing backups aren't touched. Don't switch to `recovery` to get rid of the error, because that turns the check off and the new cluster then writes into the old backups. The chart refuses that switch while archiving isn't working (it reads the live cluster, so this doesn't apply to `helm template`). To get the old data back, delete the new `Cluster` and deploy again with `recovery`.

To make Flux report this, let the release become ready only once archiving works:

```yaml
spec:
  healthCheckExprs:
    - apiVersion: postgresql.cnpg.io/v1
      kind: Cluster
      current: >-
        status.conditions.exists(c, c.type == 'Ready' && c.status == 'True') &&
        status.conditions.exists(c, c.type == 'ContinuousArchiving' && c.status == 'True')
```

A cluster that first ran with `backup.enabled: false` never gets this check, so make sure yourself that the server name is unused before you turn backups on.

## Major upgrades

Changing `image.tag` to a new major makes the operator run `pg_upgrade` in place, with downtime. That starts a new database system at timeline 1, so its WAL must not go to the old archive, and the operator doesn't check this on an upgrade. Old backups can't be used to recover to a point after the upgrade. See the [upstream docs](https://cloudnative-pg.io/documentation/current/postgres_upgrades/).

1. Check that every extension has an image for the new major. If one doesn't, this app has to wait. The distribution (`trixie`) has to stay the same too.
2. Take a backup:

   ```sh
   kubectl cnpg backup <name>-postgres --method=plugin --plugin-name=barman-cloud.cloudnative-pg.io
   ```

3. In one commit, change the image, the archive's server name, and all extension images, along with any path in them that contains the major:

   ```yaml
   image:
     repository: ghcr.io/cloudnative-pg/postgresql
     tag: 19.0-minimal-trixie
   backup:
     serverName: <name>-postgres-19
   ```

   If the upgrade fails, revert this commit. The operator then restarts the cluster on the old version.
4. Once the cluster is healthy, take a new backup with the same command. Until it completes, there is no backup of the upgraded cluster.
5. Recover from the new archive from now on:

   ```yaml
   bootstrap:
     recovery:
       serverName: <name>-postgres-19
   ```

6. Run `ANALYZE`, since `pg_upgrade` doesn't carry over the optimizer statistics. If the operator's logs mention `update_extensions.sql`, run that script as well.

Between steps 3 and 5, a cluster created from scratch would recover the old major's backup, which only works with the old image tag and an unused `backup.serverName`.

The retention policy only covers the server name in use, so the old folder stays in the bucket until you delete it.

## Uninstalling

Deleting a `Cluster` deletes its volumes. The `Cluster`, `ObjectStore` and `ExternalSecret` therefore have the `helm.sh/resource-policy: keep` annotation: uninstalling the release, renaming it, or a failed install that gets rolled back leaves the database running and archiving its WAL. Scheduled base backups do stop. Installing the release again under the same name picks everything up where it was.

The downside is that cleaning up is manual, also after changing `nameOverride` or turning off `backup.enabled`. To really delete a database:

```sh
kubectl delete cluster.postgresql.cnpg.io/<name>-postgres
kubectl delete objectstore.barmancloud.cnpg.io/<name>-postgres-backup externalsecret.external-secrets.io/<name>-cnpg-backup
```

The annotation only holds back Helm. Deleting the namespace or the `Cluster` itself still deletes the data.

## Adopting an existing cluster

With Flux, a `Kustomization` with `prune: true` deletes whatever disappears from its manifests, including a `Cluster` that this chart is about to take over. Before removing the old manifests, in a separate commit, add this annotation to the `Cluster`, `ObjectStore` and `ExternalSecret`, and check that it is on the live objects:

```yaml
kustomize.toolkit.fluxcd.io/prune: disabled
```

Then replace the manifests with the `HelmRelease`. Flux takes over existing objects of the same name. Compare `helm template` with the live objects first.

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| backup | object | `{"bucket":"home-ops-cnpg","enabled":true,"endpointURL":"https://s3.admin.mirceanton.com","externalSecret":{"itemKey":"Garage Backups - home-ops","properties":{"accessKey":"username","endpoint":"url","secretKey":"password"},"refreshInterval":"","storeKind":"ClusterSecretStore","storeName":"onepassword"},"retentionPolicy":"30d","schedule":"0 0 4,16 * * *","serverName":"","sidecar":{"env":[],"resources":{"limits":{"memory":"2Gi"},"requests":{"cpu":"10m","memory":"128Mi"}}}}` | WAL archiving and base backups to S3 with the Barman Cloud plugin. |
| backup.bucket | string | `"home-ops-cnpg"` | S3 bucket. Each server name gets its own folder in it. |
| backup.enabled | bool | `true` | Archive WALs and take base backups. Without it there is nothing to recover from, so `bootstrap.mode` must be `initdb`. |
| backup.endpointURL | string | `"https://s3.admin.mirceanton.com"` | S3 endpoint, set on the ObjectStore. If empty, only the endpoint from the secret store item is used, which a running database pod picks up only when it restarts. |
| backup.externalSecret | object | `{"itemKey":"Garage Backups - home-ops","properties":{"accessKey":"username","endpoint":"url","secretKey":"password"},"refreshInterval":"","storeKind":"ClusterSecretStore","storeName":"onepassword"}` | ExternalSecret that fetches the S3 credentials. |
| backup.externalSecret.itemKey | string | `"Garage Backups - home-ops"` | Secret store item with the credentials. |
| backup.externalSecret.properties | object | `{"accessKey":"username","endpoint":"url","secretKey":"password"}` | Names of the properties in the item. |
| backup.externalSecret.properties.accessKey | string | `"username"` | Access key ID. |
| backup.externalSecret.properties.endpoint | string | `"url"` | S3 endpoint. Empty if the item has none; `backup.endpointURL` is used instead. |
| backup.externalSecret.properties.secretKey | string | `"password"` | Secret access key. |
| backup.externalSecret.refreshInterval | string | `""` | Refresh interval, like `5m`. Empty uses the External Secrets default (1h). |
| backup.externalSecret.storeKind | string | `"ClusterSecretStore"` | Kind of the secret store. |
| backup.externalSecret.storeName | string | `"onepassword"` | Name of the secret store. |
| backup.retentionPolicy | string | `"30d"` | How long backups are kept (`d`, `w` or `m`). |
| backup.schedule | string | `"0 0 4,16 * * *"` | Base backup schedule: a cron expression that starts with a seconds field. |
| backup.serverName | string | `""` | Server name (folder in the bucket) to archive to. Defaults to `<name>-postgres`. Change it on every major upgrade. |
| backup.sidecar | object | `{"env":[],"resources":{"limits":{"memory":"2Gi"},"requests":{"cpu":"10m","memory":"128Mi"}}}` | The plugin's sidecar in the database pods. |
| backup.sidecar.env | list | `[]` | Extra environment variables. Backblaze B2, for example, needs the two `AWS_*_CHECKSUM_*` variables (see above). |
| backup.sidecar.resources | object | `{"limits":{"memory":"2Gi"},"requests":{"cpu":"10m","memory":"128Mi"}}` | Resources of the sidecar. |
| bootstrap | object | `{"mode":"recovery","recovery":{"serverName":""}}` | Where the data comes from when the cluster is created. Ignored by the operator once the cluster exists. |
| bootstrap.mode | string | `"recovery"` | `recovery` restores the latest backup from S3. `initdb` creates an empty database: use it for the first deploy of a new app, then switch to `recovery`. |
| bootstrap.recovery | object | `{"serverName":""}` | Settings for `recovery` mode. |
| bootstrap.recovery.serverName | string | `""` | Server name (folder in the bucket) to recover from. Defaults to `<name>-postgres`. |
| clusterSpec | object | `{}` | Anything else for the Cluster's `spec`, merged over what the chart renders. Lists are replaced, not merged. |
| database | object | `{"extensions":[]}` | The app's database. |
| database.extensions | list | `[]` | Extensions to create in the database, in the format of the Database resource's `spec.extensions`. |
| image | object | `{"repository":"ghcr.io/cloudnative-pg/postgresql","tag":""}` | PostgreSQL image. Set both fields in every release: Renovate only sees an image whose repository and tag are both written there. |
| image.repository | string | `"ghcr.io/cloudnative-pg/postgresql"` | Image repository. |
| image.tag | string | `""` | **Required.** Image tag, like `18.7-minimal-trixie`, optionally with a digest. There is no default on purpose: a chart upgrade can never move a cluster to another PostgreSQL major. |
| instances | int | `1` | Number of PostgreSQL instances. |
| managed | object | `{}` | Copied to the Cluster's `spec.managed`: extra `roles` and `services`. |
| monitoring | object | `{"enablePodMonitor":true}` | Monitoring settings. |
| monitoring.enablePodMonitor | bool | `true` | Let the operator create a PodMonitor. |
| nameOverride | string | `""` | Base name (the app's name). The cluster is called `<name>-postgres`; the database and its owner are called `<name>`. Defaults to the release name. |
| postgresql | object | `{"parameters":{"max_wal_senders":"10"},"pg_hba":["host all all 10.244.0.0/16 scram-sha-256"]}` | Copied to the Cluster's `spec.postgresql`, e.g. `extensions` (image volumes) and `shared_preload_libraries`. |
| postgresql.parameters | object | `{"max_wal_senders":"10"}` | PostgreSQL parameters, merged with these defaults. All values must be strings. |
| postgresql.pg_hba | list | `["host all all 10.244.0.0/16 scram-sha-256"]` | Client authentication rules, in `pg_hba.conf` format. |
| resources | object | `{"limits":{"memory":"1Gi"},"requests":{"cpu":"20m","memory":"192Mi"}}` | Resources of the PostgreSQL container. |
| storage | object | `{"size":"4Gi","storageClass":"openebs-zfs"}` | Data volume. |
| storage.size | string | `"4Gi"` | Volume size. It can grow, but not shrink. |
| storage.storageClass | string | `"openebs-zfs"` | StorageClass. Empty uses the cluster's default class. |
| walStorage | object | `{"enabled":true,"size":"2Gi","storageClass":"openebs-zfs"}` | Separate volume for the WAL. |
| walStorage.enabled | bool | `true` | Use a separate WAL volume. It can't be turned off again on an existing cluster. |
| walStorage.size | string | `"2Gi"` | Volume size. It can grow, but not shrink. |
| walStorage.storageClass | string | `"openebs-zfs"` | StorageClass. Empty uses the cluster's default class. |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)
