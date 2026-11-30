# Monitor Alloy with the platform

This sample deploys [Grafana Alloy](https://grafana.com/docs/alloy/latest/) with the
`grafana/alloy` Helm chart. Alloy sends its own metrics, logs and traces to the platform, so the
three backends get data from the first minute. Build on it to collect data from your workloads.

The sample is in [`examples/alloy/`](./examples/alloy/):

| File | Content |
| --- | --- |
| [`config.alloy`](./examples/alloy/config.alloy) | The Alloy configuration |
| [`values.yaml`](./examples/alloy/values.yaml) | Values for the `grafana/alloy` chart, with placeholders for the endpoints and the tenant |
| [`agentcredentials.yaml`](./examples/alloy/agentcredentials.yaml) | The namespace `alloy` and one AgentCredential per backend |

## What Alloy sends

| Signal | Source | Backend | Find it with |
| --- | --- | --- | --- |
| Metrics | `prometheus.exporter.self` scrapes Alloy's `/metrics` every 15 s | Mimir, through Prometheus remote-write | `alloy_build_info{job="integrations/self"}` |
| Logs | The `logging` block sends Alloy's own log lines | Loki, through the Loki push API | `{job="alloy"}` |
| Traces | The `tracing` block traces Alloy's component evaluations | Tempo, through OTLP/gRPC | `{ resource.service.name = "alloy" }` |

Every metric and log stream carries a `cluster` label. Log streams also carry `instance`, the
name of the Alloy pod.

The `tracing` block samples every trace (`sampling_fraction = 1.0`). Lower it to send less.

## Prerequisites

- The platform with the agent write routes turned on. See
  [AGENT_CREDENTIALS.md](./AGENT_CREDENTIALS.md#turn-it-on).
- The URLs of the three write hostnames, and the tenant to write to.
- `kubectl` and `helm`, run from the repository root.

## Install

1. Create the namespace `alloy` and the three AgentCredentials:

   ```bash
   kubectl apply -f docs/examples/alloy/agentcredentials.yaml
   ```

   The observability-operator writes the Secrets `alloy-metrics`, `alloy-logs` and
   `alloy-traces` next to them. Alloy reads the username and password of each one.

2. Replace the placeholders under `alloy.extraEnv` in `docs/examples/alloy/values.yaml`:

   | Variable | Placeholder | Value |
   | --- | --- | --- |
   | `CLUSTER` | `my-cluster` | A name for the cluster Alloy runs in |
   | `TENANT` | `<tenant>` | The tenant to write to, sent as `X-Scope-OrgID` |
   | `METRICS_URL` | `https://mimir.example.com/api/v1/push` | Mimir's remote-write URL |
   | `LOGS_URL` | `https://write.loki.example.com/loki/api/v1/push` | Loki's push URL |
   | `TRACES_ENDPOINT` | `tempo.example.com:443` | Tempo's OTLP/gRPC host and port, without a scheme |

3. Install the chart:

   ```bash
   helm upgrade --install alloy alloy --repo https://grafana.github.io/helm-charts \
     --version 1.16.0 --namespace alloy \
     --values docs/examples/alloy/values.yaml \
     --set-file alloy.configMap.content=docs/examples/alloy/config.alloy
   ```

The values run one Alloy pod, as a Deployment. They turn off the chart's CRDs: the config uses
none, and the cluster may already serve other versions of them.

## Verify

Check the pod and its warnings:

```bash
kubectl get pods -n alloy
kubectl logs -n alloy deploy/alloy -c alloy | grep -E 'level=(warn|error)'
```

A `401` in the logs means a credential is wrong or belongs to another backend. See
[AGENT_CREDENTIALS.md](./AGENT_CREDENTIALS.md).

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
  extraEnv:
    # ...the variables of values.yaml...
    - name: SSL_CERT_FILE
      value: /etc/ssl/gateway/ca.crt
  mounts:
    extra:
      - name: gateway-ca
        mountPath: /etc/ssl/gateway
controller:
  volumes:
    extra:
      - name: gateway-ca
        configMap:
          name: gateway-ca
```

`extraEnv` is a list: an override replaces it, so repeat the variables of `values.yaml`.

## Run on the local kind setup

[LOCAL_DEV.md](./LOCAL_DEV.md) sets up the platform on kind. Its write hostnames end in
`.localhost`, which resolves to the pod itself, and its Gateway serves a self-signed certificate.
In addition to the steps above:

1. Set the variables to the local values: `TENANT` to `default`, the hostnames to
   `mimir.localhost`, `write.loki.localhost` and `tempo.localhost`, on port 443.
2. Put the certificate in the namespace `alloy`:

   ```bash
   kubectl create configmap gateway-ca -n alloy --from-file=ca.crt=setup/config/.keys/tls.crt
   ```

   Then add the values of [Use a private certificate authority](#use-a-private-certificate-authority).
3. Resolve the three hostnames to the Envoy service. Read its cluster IP:

   ```bash
   kubectl get svc -n envoy-gateway-system \
     -l gateway.envoyproxy.io/owning-gateway-name=giantswarm-default \
     -o jsonpath='{.items[0].spec.clusterIP}'; echo
   ```

   Add it to `values.yaml`:

   ```yaml
   alloy:
     hostAliases:
       - ip: <cluster IP>
         hostnames: [mimir.localhost, write.loki.localhost, tempo.localhost]
   ```

## Uninstall

```bash
helm uninstall alloy -n alloy
kubectl delete -f docs/examples/alloy/agentcredentials.yaml
```
