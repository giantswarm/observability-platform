# MimirComponentDown

## Meaning

A Mimir component's metrics endpoint has failed every scrape for 5 minutes (`up == 0`). The
alert's `service` label names the Service, for example `mimir-distributor` or `mimir-ingester`.

The alert only fires for targets that exist. If a component has no running pods at all (scaled
to zero, or every pod deleted), its target disappears and this alert stays silent. Check the
pods anyway when Mimir misbehaves without an alert.

## Impact

It depends on the component. The Platform chart runs 3 ingesters, and Mimir writes each sample
to 3 of them, so one ingester down is tolerated.

| Component | What breaks |
|---|---|
| `mimir-distributor` | Agents can't write metrics. Pushes fail and agents retry or drop samples. This alert can't reach you then: see [Dependencies](#dependencies). |
| `mimir-ingester` | One down: nothing visible. Two or more down: writes fail and queries miss the most recent data. |
| `mimir-query-frontend` | Queries fail and dashboards are empty. The ruler queries on its own and keeps evaluating rules. |
| `mimir-querier`, `mimir-query-scheduler` | One down: the other replica takes the queries. All down: queries fail and dashboards are empty. The ruler queries on its own and keeps evaluating rules. |
| `mimir-ruler` | Recording and alerting rules aren't evaluated, so other alerts stop firing. This alert can't reach you then: see [Dependencies](#dependencies). |
| `mimir-alertmanager` | Alert notifications aren't sent, this one included: see [Dependencies](#dependencies). |
| `mimir-store-gateway` | One down: nothing visible. All down: queries over older data, which lives in object storage, fail, and so do rules that read it. |
| `mimir-compactor` | Nothing at once. Blocks pile up in object storage, and queries get slower over time. |
| `mimir-overrides-exporter` | Writes and queries keep working. The per-tenant limit metrics it exports stop. |
| `mimir-*-cache` | Queries get slower. The caches are off by default, so this only applies if you turned them on. |

When several components are down at once, look for a shared cause first: a node, object
storage, or a failed upgrade.

## Diagnosis

The commands assume the platform runs in `monitoring`, the default namespace. Replace
`<component>` with the part of the `service` label after `mimir-`, for example `distributor`.
Loki and Tempo use the same component names, so always select on `app.kubernetes.io/name=mimir`
as well.

1. Check the component's pods:

   ```bash
   kubectl get pods --namespace monitoring --selector app.kubernetes.io/name=mimir,app.kubernetes.io/component=<component>
   kubectl describe pod --namespace monitoring <pod>
   ```

   - `CrashLoopBackOff` or many restarts: go to step 2.
   - `Pending`: read the events at the bottom of `describe`. The usual causes are no node with
     enough CPU or memory, or a PersistentVolumeClaim that can't be bound. A pod that isn't
     scheduled has no scrape target, so this applies to a sibling replica or after a reschedule.
   - `Running` and ready: the process is up but its metrics can't be scraped. Go to step 3.

2. Read the logs of the failing container, including the previous run:

   ```bash
   kubectl logs --namespace monitoring <pod> --previous
   ```

   - `OOMKilled` in `describe`: the component needs more memory.
   - A configuration error right after an upgrade: the new values are wrong.
   - Errors reaching object storage (`access denied`, `no such bucket`, timeouts): check the
     credentials and the network path to the bucket. See [Object storage](../../docs/OBJECT_STORAGE.md).
   - `no space left on device`: the component's volume is full.

3. Check that the metrics endpoint of the failing pod answers. Forward to the pod itself, not
   the Service, which would pick any replica:

   ```bash
   kubectl port-forward --namespace monitoring pod/<pod> 8080:8080
   curl -s localhost:8080/ready
   curl -s localhost:8080/metrics | head
   ```

   The caches (`mimir-*-cache`) serve their metrics on port `9150` instead, with no `/ready`
   endpoint: forward `9150:9150` and query `/metrics` only.

   If the endpoint answers, look at the path between your collector and the pod. A NetworkPolicy may
   block the collector, or the collector may have lost its permissions to discover the target.

4. Check resource use and recent events. This works when Mimir itself can't answer queries.
   `kubectl top` needs metrics-server in the cluster:

   ```bash
   kubectl top pod --namespace monitoring --selector app.kubernetes.io/name=mimir
   kubectl get events --namespace monitoring --sort-by .lastTimestamp
   ```

5. If Mimir still answers queries, open the **Mimir / Overview** dashboard in Grafana for the
   overall state, then **Mimir / Writes** or **Mimir / Reads** depending on the component.
   **Mimir / Rollout progress** shows whether an upgrade is still rolling out. These dashboards
   read from Mimir, so they are empty when the read path or the ingesters are down.

## Mitigation

- **Out of memory:** raise the component's memory in your Platform chart values and upgrade the
  release. The values key uses underscores where the component name has hyphens, for example
  `mimir.mimir.store_gateway.resources` or `mimir.mimir.query_frontend.resources`. A key with
  hyphens is silently ignored. The caches take `mimir.mimir.<name>-cache.allocatedMemory`
  instead, for example `mimir.mimir.chunks-cache.allocatedMemory`. For the ingester, first check
  whether the number of active series grew, because the ingesters scale with it.
- **Failed upgrade:** first try upgrading again with only the Mimir values reverted.
  `helm rollback` rolls back the whole Platform chart, Grafana, Loki and Tempo included; if the
  upgrade migrated Grafana's database, the older Grafana may not start. Fix the values before
  upgrading again.
- **Volume full:** the ingester, store-gateway, compactor and alertmanager are StatefulSets, and
  Kubernetes doesn't let an upgrade change a StatefulSet's volume size. To grow the volumes, with
  a storage class that has `allowVolumeExpansion: true`:

  1. Raise `storage` on each of the component's PersistentVolumeClaims with `kubectl edit pvc`.
  2. Delete the StatefulSet but keep its pods:
     `kubectl delete statefulset --namespace monitoring mimir-<component> --cascade=orphan`.
  3. Set `mimir.mimir.<component>.persistentVolume.size` to the new size in the values, with
     underscores in `<component>` (for example `store_gateway`), and upgrade the release, which
     recreates the StatefulSet.

  If you can't grow the volume, an ingester's volume can be wiped to get it running again. Wipe
  only one ingester at a time and wait until it is ready again before the next: each sample is
  on 3 ingesters, so wiping one loses nothing, while wiping several at once loses the samples
  they had not yet uploaded to object storage, up to a few hours of data.
- **Pod pending:** add node capacity, or fix the storage class or volume that blocks the claim.
- **Unhealthy ring member:** after ingesters were scaled down, the logs may say "too many
  unhealthy instances in the ring". Open the ring page through the distributor and click
  **Forget** next to the instance that no longer exists:

  ```bash
  kubectl port-forward --namespace monitoring svc/mimir-distributor 8080:8080
  ```

  Then open `http://localhost:8080/ingester/ring`. Only forget an instance whose pod is gone for
  good: forgetting an ingester that still runs or still holds data can lose data. A replaced pod
  rejoins the ring under the same name and needs no action.

## Dependencies

- Mimir's ServiceMonitors, which the chart doesn't create by default: set
  `mimir.mimir.metaMonitoring.serviceMonitor.enabled: true`. A collector then scrapes them and
  writes the metrics to Mimir. Without both, this alert has no data and never fires.
- The Mimir ruler evaluates this alert and the Mimir Alertmanager sends it. If either of them, or
  the write path, is down, this alert can't reach you: watch Mimir from outside as well.
- Ingesters, store-gateways and the compactor need the object storage bucket.
- Ingesters, store-gateways, the compactor and the alertmanager keep data on PersistentVolumes.
- The components find each other through the memberlist ring.

## Further reading

Grafana's [Mimir runbooks](https://grafana.com/docs/mimir/latest/manage/mimir-runbooks/) have
no section for this alert, but these cover the same failures:

- [MimirIngesterUnhealthy](https://grafana.com/docs/mimir/latest/manage/mimir-runbooks/#mimiringesterunhealthy):
  forgetting ring members.
- [MimirRequestErrors](https://grafana.com/docs/mimir/latest/manage/mimir-runbooks/#mimirrequesterrors):
  crashing and out-of-memory components.
- [Ingester hit the disk capacity](https://grafana.com/docs/mimir/latest/manage/mimir-runbooks/#ingester-hit-the-disk-capacity)
  and [MimirCompactorHasRunOutOfDiskSpace](https://grafana.com/docs/mimir/latest/manage/mimir-runbooks/#mimircompactorhasrunoutofdiskspace):
  full volumes.
