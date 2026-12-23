# Monitor Alloy with the platform

This sample deploys [Grafana Alloy](https://grafana.com/docs/alloy/latest/) with the Giant Swarm
Alloy chart from [alloy-app](https://github.com/giantswarm/alloy-app). Alloy sends its own
metrics, logs and traces to the platform, so the three backends get data from the first minute.
Build on it to collect data from your workloads. Forward your components to the outputs
`prometheus.remote_write.platform`, `loki.write.platform` and `otelcol.exporter.otlp.platform`,
which already carry the endpoints, the tenant and the credentials.

The sample is in [`examples/alloy/`](./examples/alloy/).

## What Alloy sends

| Signal | Source | Backend | Find it with |
| --- | --- | --- | --- |
| Metrics | `prometheus.scrape` scrapes Alloy's own metrics from `prometheus.exporter.self` every 15 s | Mimir, through Prometheus remote-write | `alloy_build_info{job="integrations/self"}` |
| Logs | The `logging` block sends Alloy's own log lines | Loki, through the Loki push API | `{job="alloy"}` |
| Traces | The `tracing` block traces Alloy's component evaluations | Tempo, through OTLP/gRPC | `{ resource.service.name = "alloy" }` |

Every metric and log stream carries a `cluster` label. Log streams also carry `job="alloy"`,
`component="alloy"` and `instance`, the name of the Alloy pod.

The `tracing` block samples every trace (`sampling_fraction = 1.0`). Lower it to send less.

## Prerequisites

- The platform with the agent write routes turned on. See
  [AGENT_CREDENTIALS.md](./AGENT_CREDENTIALS.md#turn-it-on).
- The URLs of the three write hostnames, and the tenant to write to.
- `kubectl` and `helm`, run from the repository root.

## Install

1. Create the namespace `alloy` and the three AgentCredentials of
   [`agentcredentials.yaml`](./examples/alloy/agentcredentials.yaml):

   ```bash
   kubectl apply -f docs/examples/alloy/agentcredentials.yaml
   ```

   The observability-operator writes the Secrets `alloy-metrics`, `alloy-logs` and
   `alloy-traces` next to them. Alloy loads each one into its environment, under the prefix
   `METRICS_`, `LOGS_` or `TRACES_`. Alloy loads them only when it starts. After a
   [rotation](./AGENT_CREDENTIALS.md#rotate-and-revoke), restart Alloy with
   `kubectl rollout restart -n alloy deploy/alloy`.

2. Replace the placeholders under `alloy.alloy.extraEnv` in
   [`values.yaml`](./examples/alloy/values.yaml).
   The endpoints are in the [backend table](./AGENT_CREDENTIALS.md#push-with-agentcredentials):

   | Variable | Placeholder | Value |
   | --- | --- | --- |
   | `CLUSTER` | `my-cluster` | A name for the cluster Alloy runs in |
   | `TENANT` | `<tenant>` | The tenant to write to, sent as `X-Scope-OrgID` |
   | `METRICS_URL` | `https://mimir.example.com/api/v1/push` | Mimir's Prometheus remote-write endpoint |
   | `LOGS_URL` | `https://write.loki.example.com/loki/api/v1/push` | Loki's push API endpoint |
   | `TRACES_ENDPOINT` | `tempo.example.com:443` | Tempo's OTLP/gRPC endpoint, without a scheme |

3. Install the chart with [`config.alloy`](./examples/alloy/config.alloy):

   ```bash
   helm upgrade --install alloy oci://gsoci.azurecr.io/charts/giantswarm/alloy \
     --version 0.25.1 --namespace alloy \
     --values docs/examples/alloy/values.yaml \
     --set-file alloy.alloy.configMap.content=docs/examples/alloy/config.alloy
   ```

The chart wraps the upstream `grafana/alloy` chart under the key `alloy`. The sample values run
one Alloy pod and turn off the chart's parts for Giant Swarm clusters, so the chart installs on
any Kubernetes cluster. `values.yaml` explains each value.

## Verify

Check the pod and its warnings:

```bash
kubectl get pods -n alloy
kubectl logs -n alloy deploy/alloy -c alloy | grep -E 'level=(warn|error)'
```

A `401` in the logs means a credential is wrong or belongs to another backend. Test each
credential with `curl`, as in [Push with a credential](./AGENT_CREDENTIALS.md#push-with-a-credential).

Open Grafana's Explore view and run the queries of [What Alloy sends](#what-alloy-sends) against
the Mimir, Loki and Tempo datasources. Or query through the
[Observability Platform API](./EXTERNAL_API.md), with `API` and `AUTH` set as in
[Send data](./EXTERNAL_API.md#send-data) and the tenant of `TENANT` in `X-Scope-OrgID`:

```bash
curl -sS -G "${AUTH[@]}" "$API/prometheus/api/v1/query" --data-urlencode 'query=alloy_build_info{job="integrations/self"}'
curl -sS -G "${AUTH[@]}" "$API/loki/api/v1/query_range" --data-urlencode 'query={job="alloy"}'
curl -sS -G "${AUTH[@]}" "$API/tempo/api/search" --data-urlencode 'tags=service.name=alloy'
```

## Use a private certificate authority

Alloy checks the write hostnames' certificates against the system roots. If your Gateway's
certificate comes from a private certificate authority, mount its certificate and point
`SSL_CERT_FILE` at it. Add this to `values.yaml`, with the certificate in a ConfigMap named
`gateway-ca` under the key `ca.crt`:

```yaml
alloy:
  alloy:
    extraEnv:
      # ...the variables of values.yaml...
      - name: SSL_CERT_FILE
        value: /etc/ssl/gateway/ca.crt
    mounts:
      extra:
        # The chart's default. Alloy writes its data there.
        - name: alloy-tmp
          mountPath: /tmp/alloy
        - name: gateway-ca
          mountPath: /etc/ssl/gateway
  controller:
    volumes:
      extra:
        # The chart's default.
        - name: alloy-tmp
          emptyDir: {}
        - name: gateway-ca
          configMap:
            name: gateway-ca
```

`extraEnv`, `mounts.extra` and `volumes.extra` are lists: an override replaces them, so repeat
the variables of `values.yaml` and the chart's `alloy-tmp` volume.

## Uninstall

```bash
helm uninstall alloy -n alloy
kubectl delete -f docs/examples/alloy/agentcredentials.yaml
```

Deleting the AgentCredentials revokes them. See
[Rotate and revoke](./AGENT_CREDENTIALS.md#rotate-and-revoke).
