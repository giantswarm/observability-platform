# Operations

Alerts on the platform's own components, and the runbooks they link.

The alerts come from Giant Swarm's [prometheus-rules](https://github.com/giantswarm/prometheus-rules)
chart, the rules Giant Swarm runs on its own installations, adapted to this chart. They are
rendered without Giant Swarm-only labels, and each one links its runbook in [`runbooks/`](runbooks/).

> [!NOTE]
> The Platform chart doesn't install these alerts yet. This index grows as they are added.

## Alert groups

Each group switches on the alerts for one component. They need only that component's own
metrics.

| Group | Metrics it needs |
|---|---|
| `mimir` | Mimir's own metrics, scraped through its ServiceMonitors. The chart doesn't create them by default: set `mimir.mimir.metaMonitoring.serviceMonitor.enabled: true` and run a collector that reads ServiceMonitors. |

## Alerts

All of these alerts are `severity: page`. "Working hours" means Giant Swarm only acts on the
alert during working hours on its own installations. Route those alerts accordingly if you don't
want them to wake anyone up.

| Alert | Group | Severity | Working hours | Runbook |
|---|---|---|---|---|
| MimirComponentDown | `mimir` | `page` | yes | [MimirComponentDown](runbooks/MimirComponentDown.md) |
