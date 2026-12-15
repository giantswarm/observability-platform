# MimirComponentDown

## Meaning

A Mimir component's metrics endpoint has failed every scrape for 5 minutes (`up == 0`). The
alert's `service` label names the Service, for example `mimir-distributor` or `mimir-ingester`.

The alert only fires for targets that exist. If a component has no running pods at all (scaled
to zero, or every pod deleted), its target disappears and this alert stays silent. Check the
pods anyway when Mimir misbehaves without an alert.

## Impact

It depends on the component:

| Component | What breaks |
|---|---|
| `mimir-distributor`, `mimir-gateway` | Agents can't write metrics. Pushes fail and agents retry or drop samples. |
| `mimir-ingester` | Writes fail or slow down, and queries miss the most recent data. |
| `mimir-querier`, `mimir-query-frontend`, `mimir-query-scheduler` | Queries fail: dashboards are empty, and the ruler can't evaluate rules. |
| `mimir-ruler` | Recording and alerting rules aren't evaluated, so other alerts stop firing. |
| `mimir-alertmanager` | Alert notifications aren't sent. |
| `mimir-store-gateway` | Queries over older data, which lives in object storage, fail. |
| `mimir-compactor` | Nothing at once. Blocks pile up in object storage, and queries get slower over time. |
| `mimir-*-cache` | Queries get slower. |

When several components are down at once, look for a shared cause first: a node, object
storage, or a failed upgrade.

## Diagnosis

The commands assume the platform runs in `monitoring`, the default namespace. Replace
`<component>` with the part of the `service` label after `mimir-`, for example `distributor`.

1. Check the component's pods:

   ```bash
   kubectl get pods -n monitoring -l app.kubernetes.io/component=<component>
   kubectl describe pod -n monitoring <pod>
   ```

   - `CrashLoopBackOff` or many restarts: go to step 2.
   - `Pending`: read the events at the bottom of `describe`. The usual causes are no node with
     enough CPU or memory, or a PersistentVolumeClaim that can't be bound.
   - `Running` and ready: the process is up but its metrics can't be scraped. Go to step 3.

2. Read the logs of the failing container, including the previous run:

   ```bash
   kubectl logs -n monitoring <pod> --previous
   ```

   - `OOMKilled` in `describe`: the component needs more memory.
   - A configuration error right after an upgrade: the new values are wrong.
   - Errors reaching object storage (`access denied`, `no such bucket`, timeouts): check the
     credentials and the network path to the bucket. See [Object storage](../../docs/OBJECT_STORAGE.md).
   - `no space left on device`: the component's volume is full.

3. Check that the metrics endpoint answers:

   ```bash
   kubectl port-forward -n monitoring svc/mimir-<component> 8080:8080
   curl -s localhost:8080/ready
   curl -s localhost:8080/metrics | head
   ```

   The caches (`mimir-*-cache`) serve their metrics on port `9150` instead, with no `/ready`
   endpoint: forward `9150:9150` and query `/metrics` only.

   If the endpoint answers, look at the path between your collector and the pod. A NetworkPolicy may
   block the collector, or the collector may have lost its permissions to discover the target.

4. In Grafana, open the **Mimir / Overview** dashboard for the overall state, then
   **Mimir / Writes** or **Mimir / Reads** depending on the component. **Mimir / Rollout progress**
   shows whether an upgrade is still rolling out.

## Mitigation

- **Out of memory:** raise the component's memory under `mimir.mimir.<component>.resources` in
  your Platform chart values and upgrade the release. For the ingester, first check on
  **Mimir / Writes** whether the number of active series grew, because the ingesters scale with
  it.
- **Failed upgrade:** roll the Platform chart back with `helm rollback` to the last working
  revision, then fix the values before upgrading again.
- **Volume full:** expand the PersistentVolumeClaim if your storage class allows it, or give the
  component a larger volume in the values. Wiping an ingester's volume loses the samples it has
  not yet uploaded to object storage, up to about two hours of data, so do it only to get
  writes working again.
- **Pod pending:** add node capacity, or fix the storage class or volume that blocks the claim.
- **Unhealthy ring member:** if a pod was replaced and the logs say "too many unhealthy instances
  in the ring", open the ring page through the distributor and click **Forget** next to the
  instance that no longer exists:

  ```bash
  kubectl port-forward -n monitoring svc/mimir-distributor 8080:8080
  ```

  Then open `http://localhost:8080/ingester/ring`.

## Dependencies

- A collector scrapes the Mimir ServiceMonitors and writes the metrics to Mimir. Without one,
  this alert has no data.
- Ingesters, store-gateways and the compactor need the object storage bucket.
- Ingesters, store-gateways and the compactor keep data on PersistentVolumes.
- The components find each other through the memberlist ring.

## Further reading

- [Grafana Mimir runbooks](https://grafana.com/docs/mimir/latest/manage/mimir-runbooks/): Grafana's
  own runbooks for Mimir. They name their alerts differently, and none of them matches this alert.
