# Restore Grafana from a backup

This guide restores Grafana's PostgreSQL database from its backups (see
[GRAFANA_DATABASE.md](./GRAFANA_DATABASE.md#backups)).

The restore replaces the `grafana-postgresql` cluster with a new one, recovered from the latest
base backup before a point in time, plus the archived WAL up to that point:

- **What's lost:** every change made after that point.
- **Impact while recovering:** Grafana is down while the new cluster recovers, a few minutes for
  a small database.
- **What comes back:** everything as it was at that point: dashboards, dashboard folders and
  their permissions, alert rules, datasources, users and their preferences. That includes API
  keys and service-account tokens deleted or revoked since. Review them at the end (see
  [Review credentials](#7-review-credentials)).

## Before you start

- **Backups exist.** At least one `Backup` completed before the point you restore to:

  ```bash
  kubectl get backup.postgresql.cnpg.io -n monitoring --sort-by=.metadata.creationTimestamp
  ```

- **Grafana's secret key is the same.** The Secret `grafana-secret-key` must still hold the key
  Grafana used when the backup was taken. Grafana encrypts datasource passwords, contact-point
  secrets and SSO client secrets with it; restored under another key, they can't be read. If
  the Secret is gone, recreate it from the copy you kept outside the cluster before you start.

- **Pick the point to restore to,** in UTC and RFC 3339, for example `2026-11-24T10:48:46Z`:
  after the end of a completed base backup, and before the mistake. Without one, the restore
  replays the whole WAL archive and brings back the latest state, mistakes included. Use that
  only for a lost cluster.

## 1. Choose the paths

The restore reads the backups from where they are now, and the new cluster writes its own
backups to a **new** path: it starts a new timeline, and barman refuses to archive it on top of
the old one. If it writes to the old path, the `plugin-barman-cloud` container of the primary logs
`WAL archive check failed for server grafana-postgresql: Expected empty archive`.

| | Value |
| --- | --- |
| Read from | The current backup path: `s3://<bucket>/` by default, where `<bucket>` is `global.objectStorage.buckets.grafanaPostgresql`, or `grafana.postgresqlCluster.backup.destinationPath` if you set it, for example after an earlier restore. |
| Write to | A new path in the same bucket, for example `s3://<bucket>/restore-2026-11-24/`. |

## 2. Write the restore values

Edit your platform values file (see [INSTALL.md](./INSTALL.md#step-1--write-the-platform-values)).
The Grafana values go through three states: before the restore, during it (this step), and after
it (step 6).

**Before:** backups on, written to the default path `s3://<bucket>/`. If an earlier restore set
`backup.destinationPath`, that path is the current one.

```yaml
grafana:
  postgresqlCluster:
    backup:
      enabled: true
```

**During the restore:** add the new backup path, which stays after the restore, and the recovery
values, which read the current path:

```diff
 grafana:
   postgresqlCluster:
     backup:
       enabled: true
+      # The new path. Keep it after the restore.
+      destinationPath: s3://<bucket>/restore-2026-11-24/
+    recovery:
+      enabled: true
+      # The current backup path.
+      destinationPath: s3://<bucket>/
+      # The point to restore to. Leave it out to restore the latest state.
+      recoveryBackupTime: "2026-11-24T10:48:46Z"
```

Don't run the install script yet: CNPG recovers only when it creates the cluster. With Flux,
read [step 4](#4-run-the-install-script) first: the values go in before you delete the cluster.

## 3. Delete the cluster

> **This deletes the cluster and its volumes.** Everything after the point you restore to is
> lost. Grafana fails until the new cluster is up.

```bash
kubectl delete cluster.postgresql.cnpg.io grafana-postgresql -n monitoring --wait
```

## 4. Run the install script

Run the install script with your copy of `config.env`, as in
[INSTALL.md](./INSTALL.md#step-3--configure-and-install). It's safe to run again:

```bash
LOCAL_CONFIG="$HOME/observability-platform/config.env" setup/scripts/install.sh
```

On Windows, in PowerShell:

```powershell
$env:LOCAL_CONFIG = "$HOME\observability-platform\config.env"
setup\scripts\install.ps1
```

The upgrade recreates the cluster, and CNPG recovers it from the backups.

If you manage the release yourself, upgrade it with your platform values instead:

- **With Helm:** run `helm upgrade` with your platform values, after step 3.
- **With GitOps (Flux):** the order is reversed. Commit the restore values first, and let Flux
  upgrade the release while the old cluster still runs: that changes nothing yet. Then delete the
  cluster (step 3). With drift detection on, Flux recreates it, now with the recovery values.
  With drift detection off, a plain reconcile does nothing, so force an upgrade:
  `flux reconcile helmrelease <name> -n <namespace> --force`. Deleting the cluster before the
  recovery values reach the release gives an empty database when drift detection is on.

Wait for the new cluster:

```bash
kubectl wait cluster.postgresql.cnpg.io/grafana-postgresql -n monitoring \
  --for=condition=Ready --timeout=30m
```

## 5. Restart Grafana

The new cluster has a new password for Grafana's database user. Restart Grafana to read it:

```bash
kubectl rollout restart deployment/grafana -n monitoring
kubectl rollout status deployment/grafana -n monitoring
```

Check what you restored, for example the dashboard you deleted. Grafana's `/api/health` reports
`"database": "ok"`.

## 6. Turn recovery off

**After the restore:** remove the recovery values, and keep the new backup path:

```diff
 grafana:
   postgresqlCluster:
     backup:
       enabled: true
       destinationPath: s3://<bucket>/restore-2026-11-24/
-    recovery:
-      enabled: true
-      destinationPath: s3://<bucket>/
-      recoveryBackupTime: "2026-11-24T10:48:46Z"
```

Run the install script again. This upgrade is the step that turns recovery off: don't skip it.

```bash
LOCAL_CONFIG="$HOME/observability-platform/config.env" setup/scripts/install.sh
```

On Windows, in PowerShell:

```powershell
$env:LOCAL_CONFIG = "$HOME\observability-platform\config.env"
setup\scripts\install.ps1
```

If you manage the release yourself, upgrade it with the edited values.

The cluster keeps running. Left on, recovery would restore to the same point in time again the
next time the cluster is recreated.

Check that backups work on the new path (see
[Check that backups work](./GRAFANA_DATABASE.md#check-that-backups-work)).

The old path keeps the backups from before the restore **until you delete them**: retention
applies only to the path the backup `ObjectStore` writes to, the new one. Delete them once a base
backup on the new path has completed, or let a lifecycle rule on the bucket expire them.

Keep the old backups until you are sure you won't need a point from before the restore: deleting them can't be undone.

barman keeps a path's backups under `grafana-postgresql/`, the cluster's name. Delete only that
prefix of the old path: when the old path is the bucket root, the new path is inside it. With
the AWS CLI, for example (leave out `--endpoint-url` for AWS S3), first list what it would delete:

```bash
aws s3 rm --recursive --dryrun <old path>grafana-postgresql/ --endpoint-url https://<endpoint>
```

Then run the same command without `--dryrun`.

## 7. Review credentials

The restore brings back Grafana's state at the point you restored to. Anything deleted or
revoked after it is back, and must be removed again:

- **Users** deleted since: *Administration › Users and access › Users*.
- **API keys and service-account tokens** revoked since: *Administration › Users and access ›
  Service accounts*. A token that was revoked because it leaked is valid again until you revoke
  it.
- **Datasources and contact points** whose secrets changed since: they have their old values.
  Rotate the secrets again.

Changes made after that point, such as new users, dashboards and alert rules, are gone. Recreate
them.
