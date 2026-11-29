# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Add `make installer`, which packages the install script, its configuration, the values files and the docs into a tar archive.

### Changed

- Move the local profile to `values/observability-platform-local.yaml`.

## [0.1.0] - 2026-11-28

### Fixed

- Keep accepting Loki log writes while one write pod restarts.
- Deliver Loki alerts to Mimir Alertmanager.
- Store Loki recording rule results in Mimir.
- The local kind cluster inherits no DNS search domain from the host. A host search domain no longer slows in-cluster lookups.
- The `helm.sh/chart` label is valid for long chart versions: the 63-character cut trims the whole trailing run of `-`, `.` and `_`.
- `docs/OBJECT_STORAGE.md` covers Tempo. It no longer documents an empty credentials Secret.

### Changed

- `setup/scripts/install.sh` installs the charts from `oci://gsoci.azurecr.io/charts/giantswarm` instead of the Helm catalogs.
- Loki runs in Distributed mode by default.
- Move `hack/local/` to `setup/`: the scripts go to `setup/scripts/` and their configuration, `config.env` included, to `setup/config/`. Run `setup/scripts/install.sh`.
- Rename the target file of `make verify` from `tests/ats/target.env` to `.env.verify` at the repository root.
- The Platform chart values of the local setup move from `hack/local/values.yaml` to `values/observability-platform.yaml`. `hack/local/values-azure.yaml` is gone: `LOCAL_BACKEND=azure` sets the backend itself.
- Run Mimir ingesters and store-gateways without zones.
- **Breaking:** Grafana runs on a CloudNativePG PostgreSQL cluster by default, so its users, dashboards and alert rules survive restarts. Before upgrading, install the CNPG operator release with `values/cloudnative-pg.yaml` and create the Secret `grafana-secret-key`, or keep Grafana on SQLite. See `docs/GRAFANA_DATABASE.md`.
- Move the documentation from `doc/` to `docs/`. Links to the old paths break. The chart's render errors, values comments and install notes name the new paths.
- Rewrite the README as an overview. The install steps, the pre-install notes and the network access list move to `docs/INSTALL.md`.
- Enable AgentCredential support in the observability-operator. Upgrade the observability-operator release with the new `values/observability-operator.yaml`: without it, no htpasswd Secret reaches `monitoring` and every push gets a 500.
- **Breaking:** Upgrade Grafana app from 2.42.0 to 2.44.0. Its Deployment selector changes, so delete the `grafana` Deployment in `monitoring` before upgrading the release.
- Upgrade Loki app from 0.48.0 to 0.50.1. Loki reads object storage from `loki.loki.loki.storage.object_store`. Remove `loki.loki.loki.storage.azure`.
- Upgrade Mimir app from 0.30.1 to 0.31.0, with Mimir 3.2.4. It adds the cluster-scoped `mimir-ruler` PriorityClass.
- Install observability-operator 0.88.0 in the local kind setup. Uninstalling the chart now deletes the default `GrafanaOrganization` instead of leaving it stuck.
- Install the observability-operator as its own release, before this chart, with `values/observability-operator.yaml`.
- Require `global.objectStorage.backend`, with no default. It accepts `azure` and `s3`.
- Mimir and Tempo read the backend from the `OBS_BACKEND` key of the object storage ConfigMap.
- Loki reads the backend from the `OBS_BACKEND` key of the object storage ConfigMap.
- **Breaking:** `localBlobStorage` is renamed `localObjectStorage`. `localBlobStorage.init.image` moves to `localObjectStorage.azurite.initImage`.
- The local kind setup runs the `s3` backend with Garage by default.
- `docs/LOCAL_DEV.md` covers both local stores.
- Update github/codeql-action to v4.39.4 (giantswarm/observability-platform#188)

### Added

- Add `make verify-health` to check the health of a running platform without writing to it.
- Back up Grafana's PostgreSQL database to the platform's `s3` object storage with the barman-cloud plugin release. Require cert-manager.
- Add the `global.objectStorage.buckets.grafanaPostgresql` bucket, default `grafana-postgresql`. The local Garage and Azurite stores create it.
- The local kind setup installs cert-manager and the barman-cloud plugin, and backs Grafana up to Garage.
- `setup/scripts/install.sh` installs the platform on any cluster with `values/observability-platform.yaml`, plus only the prerequisites turned on in `setup/config/config.env`. `docs/INSTALL.md` uses it.
- Add the CNPG operator release to the local kind setup.
- The values schema covers `grafana.postgresqlCluster` and the SQLite opt-out's `null` values.
- Add `make verify` to check a running platform on any cluster.
- Add agent write routes for Mimir, Loki and Tempo.
- Create one AgentCredential per backend in the local kind setup, in namespace `agents`.
- Add the app-test-suite smoke test in CI: workloads ready, Grafana up, and one write/read round trip per signal.
- Enable Mimir Alertmanager.
- Load Alertmanager config Secrets into Mimir Alertmanager through the observability-operator. See `docs/ALERTING.md`.
- Add a default Alertmanager config Secret for `global.tenant`. Its config lives in `files/alertmanager/alertmanager.yaml`.
- Give Grafana's default organization (org 1) the platform's datasources, with alerting access while Mimir's Alertmanager is enabled.
- Enable Tempo by default. It runs multi-tenant and stores traces in Azure Blob.
- Add the `tempo` Azure Blob container configuration.
- Add `docs/GATEWAY.md`. It installs Envoy Gateway and cert-manager, and creates the Gateway, its certificate and its DNS record.
- List the network access the platform needs in the README.
- Run the observability-operator with only its GrafanaOrganization and Dashboard controllers.
- Add the Observability Platform API wiring for Loki and Mimir
- Route Tempo traffic through the Observability Platform API.
- Add Tempo to `docs/EXTERNAL_API.md` and `docs/LOCAL_DEV.md`.
- Serve Grafana over HTTPS at `https://grafana.localhost:8443` in the local kind setup.
- Add `docs/EXTERNAL_API.md`, walking through values and requests.
- `docs/EXTERNAL_API.md` links `docs/GATEWAY.md` and covers the egress of the Envoy proxy pods: DNS, JWKS, xDS and backends.
- Add `make local-up`, `make local-token` and `make local-down`. They run the chart and the external API on kind.
- Add a kind port mapping to the local setup. Envoy Gateway serves Grafana at `grafana.localhost:8080` and the external API at `observability.localhost:8080`.
- Add support for deploying the stack locally, with Azurite managing object storage  
- Document logging in to Grafana in `docs/LOCAL_DEV.md`.
- Print the Grafana port-forward and login in the `helm install` output, and flag the missing datasources when the operator is disabled.
- Add `docs/OBJECT_STORAGE.md`, walking through provisioning the Azure Blob Storage account, containers and credentials secret that Mimir and Loki need.
- Add `docs/EKS_CLUSTER.md`, walking through creating the AWS EKS cluster the platform runs on with `eksctl` — node sizing, the `gp3` default StorageClass the CSI driver needs, metrics-server, measured resource usage and teardown.
- Add Artifact Hub metadata (`artifacthub.io/license`, `artifacthub.io/links`) in the chart template ([roadmap#3940](https://github.com/giantswarm/roadmap/issues/3940)).
- Add the `observability-platform` umbrella chart skeleton.
- Add helm-unittest suites for the object storage guards and ConfigMap. `make helm-test` runs them.
- Add the `s3` object storage backend for Mimir, Loki and Tempo. It works with AWS S3 and S3-compatible stores.
- Add the `global.objectStorage.s3.endpoint`, `global.objectStorage.s3.region` and `global.objectStorage.s3.insecure` values. Backend `s3` requires `endpoint`.
- Add the optional `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` keys to the credentials Secret. Without them, Mimir, Loki and Tempo use IRSA or the instance role.
- Run a dev Garage with `localObjectStorage.enabled` and `backend: s3`. A Job creates the five buckets.
- Add `LOCAL_BACKEND` to `make local-up`. `LOCAL_BACKEND=azure` runs Azurite.
- Add a helm-unittest suite for the local object stores.

### Removed

- Remove the render guards that reject `azure.accountName` and `azure.connectionString` under `localObjectStorage.enabled`. The chart ignores both values there.

### Changed

- Stop shipping Giant Swarm's Alertmanager routing with the observability-operator release (`values/observability-operator.yaml`).
- The external API routes attach only to the Gateway listener named `https`, so the API is no longer served over plain HTTP.
- Update `observability-operator` from 0.72.2 to 0.85.0.
- Update `observability-platform-api` from 0.4.0 to 0.5.0.
- Set project description and update header of the README
- Regenerated `.circleci` config with `devctl gen circleci` — adopt the dynamic-config setup workflow (`config.yml` + `workflows.yml`) and bump the architect orb to v9.5.2.
- Rename `app.giantswarm.io` label to `application.giantswarm.io`

### Fixed

- Fixed Loki ingestion on the local profile. `values-local.yaml` sets `replication_factor` to 1, matching the single `loki-write` replica.
- Fixed the Grafana Tempo datasource URL by pinning the Tempo service names with `tempo.tempo.fullnameOverride: tempo`.
- fixed DNS resolutions by setting `mimir.global.dnsService` back to `kube-dns`.
- Fixed failing build-artifact CI job, added `.ats/main.yaml` skipping all app-test-suite scenarios
- Fixed the failing `build-chart` CI job, added `.abs/.kube-linter.yaml` excluding the checks that the vendored `mimir`, `loki` and `grafana` wrappers trip.

[Unreleased]: https://github.com/giantswarm/observability-platform/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/giantswarm/observability-platform/releases/tag/v0.1.0
