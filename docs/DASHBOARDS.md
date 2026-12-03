# Dashboards

The chart installs Giant Swarm's curated public dashboards from
[giantswarm/dashboards](https://github.com/giantswarm/dashboards) as a subchart. Each dashboard is
a ConfigMap in `monitoring`. The observability-operator loads them into Grafana's Default
organization, `Main Org.`, in folders such as `Observability/Mimir` and `Kubernetes`.

The dashboards need the observability-operator (`observabilityOperator.enabled`).

## Empty until metrics arrive

The dashboards read the data of `global.tenant`, through the Default organization's datasources.
The chart ships no ServiceMonitors and no metrics collectors, so the dashboards stay empty until
something collects metrics into that tenant: for example the platform components' own metrics, or
Kubernetes metrics from kube-state-metrics, the kubelet and node-exporter. See
[Agent credentials](AGENT_CREDENTIALS.md) to push metrics from an agent.

The dashboards don't need Giant Swarm's `cluster_id` or `installation` labels. When metrics
carry a `cluster_id` label, the dashboards' cluster selector lists its values.

## Choose the dashboards

The dashboards come in capabilities. `observability` and `kubernetes` are on by default:

| Capability | Dashboards for | Default |
|---|---|---|
| `observability` | Mimir, Loki, Tempo, Alloy, Memcached, Kafka, KEDA | on |
| `kubernetes` | The Kubernetes control plane, nodes and workloads | on |
| `cloud` | AWS, Karpenter, nodes and webhooks | off |
| `security` | Dex, certificates, policies | off |
| `networking` | Cilium, Envoy Gateway, ingress, DNS | off |
| `app_platform` | Flux, managed apps | off |

Turn a capability on or off in the values:

```yaml
dashboards:
  networking:
    enabled: true
  kubernetes:
    enabled: false
```

To install none of them, for example to bring your own, set `dashboards.enabled: false`.

## Your own dashboards

The operator loads any ConfigMap with the label `app.giantswarm.io/kind: dashboard`, in any
namespace. Each data key holds one dashboard's JSON. Two annotations place it:

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: my-dashboard
  namespace: monitoring
  labels:
    app.giantswarm.io/kind: dashboard
  annotations:
    observability.giantswarm.io/organization: Main Org.
    observability.giantswarm.io/folder: My team
data:
  my-dashboard.json: |
    { ... }
```

## Without the Default organization

With `defaultOrganization.enabled: false`, the dashboards still land in `Main Org.`, which always
exists as Grafana's org 1. That organization then has no datasources from the operator, so the
dashboards show no data until you add datasources to it.
