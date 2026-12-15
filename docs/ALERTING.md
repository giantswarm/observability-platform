# Alerting

The Mimir ruler and the Loki ruler send alerts to Mimir Alertmanager. Alertmanager routes them
to your receivers. Grafana shows the alerts of `global.tenant` in the default organization.

The Loki ruler sends each alert under the tenant of its rule. It writes recording rule results to
Mimir under the same tenant. Each rule group runs on one `loki-ruler` replica.

If mimir is not enabled (`mimir.enabled: false`), you should turn loki remote_write off:

```yaml
loki:
  loki:
    loki:
      structuredConfig:
        ruler:
          alertmanager_url: ""
          remote_write:
            enabled: false
```

Alerts on the platform's own components, and their runbooks, are listed in
[Operations](../operations/README.md).

Each tenant has one Alertmanager config, stored in one Secret. A tenant without a Secret uses
the fallback config: one receiver with no integrations.

## Default config

The chart creates the Secret `alertmanager-config` for `global.tenant`. It needs these values:

- `defaultAlertmanagerConfig.enabled`
- `defaultOrganization.enabled`
- `observabilityOperator.enabled`
- `mimir.enabled`
- `mimir.mimir.alertmanager.enabled`

The Secret holds one key, `alertmanager.yaml`. It routes every alert to the `default` receiver.
That receiver has no integrations.

To use your own config, follow the steps below.

## Provide a config

Before you create the Secret:

- Create the `GrafanaOrganization` that lists the tenant.
- For `global.tenant`, set `defaultAlertmanagerConfig.enabled: false`.

Then create a Secret in any namespace.

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: my-alertmanager-config
  namespace: monitoring
  labels:
    observability.giantswarm.io/kind: alertmanager-config
    observability.giantswarm.io/tenant: default
stringData:
  alertmanager.yaml: |
    route:
      receiver: webhook
      group_by: [alertname]
    receivers:
      - name: webhook
        webhook_configs:
          - url: https://example.com/alerts
```

- `observability.giantswarm.io/tenant` holds the Mimir tenant the config applies to. The
  operator loads the Secret only when a `GrafanaOrganization` names this tenant under
  `spec.tenants`. The chart creates the default organization. It adds `global.tenant` to the
  organization's `spec.tenants`.
- `alertmanager.yaml` holds the full [Alertmanager config](https://prometheus.io/docs/alerting/latest/configuration/).
  It replaces the fallback config.
- Every other key ending in `.tmpl` is a [notification template](https://prometheus.io/docs/alerting/latest/notifications/).
  Reference it by its key name.

The observability-operator loads the Secret into Mimir Alertmanager. It reloads the Secret on
every change. Deleting the Secret deletes the tenant's config.

## Check the config

The operator logs every load and every rejected config:

```bash
kubectl logs -n monitoring -l app.kubernetes.io/name=observability-operator | grep alertmanager
```

Read back the loaded config in Grafana:

1. Open Grafana in the organization that lists the tenant.
2. Go to **Alerting** > **Contact points**.
3. In the **Choose Alertmanager** selector, pick **GS Mimir Alertmanager**. An organization with
   several alerting tenants has one **GS Mimir Alertmanager (&lt;tenant&gt;)** per tenant.
4. Check the receivers of your config.
5. Go to **Alerting** > **Notification policies** to check its routes.
