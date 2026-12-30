# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Deploy Grafana Alloy from a sample that sends its own metrics, logs and traces to the platform.
- Let agents push to the external API with AgentCredentials on `observability-basicauth.<domain>`, with or without an OIDC issuer (`observability-platform-api.basicAuth.agentCredential`, off by default). The local setup turns it on.

### Changed

- Team Moose now owns this repository.
- Document how to delete old Grafana backups after a restore and how to find why backups fail.
- Update observability-platform-api to 0.7.0. Its Basic Auth routes no longer forward the `Authorization` header to Mimir and Loki.
- Default `observability-platform-api.basicAuth.hostname` to `observability-basicauth.<domain>`: a release with `basicAuth.enabled` and no hostname rendered no Basic Auth route before, and now renders the read routes.

## [0.3.0] - 2026-12-09

### Added

- Install Giant Swarm's curated dashboards into Grafana's Default organization.
- Install from Windows with the PowerShell script `setup/scripts/install.ps1`.
- Restore Grafana's database to a point in time from its backups.

### Changed

- Pull the dependency charts from the gsoci.azurecr.io OCI registry.
- Publish the Platform chart to the private registry `gsociprivate.azurecr.io`.

### Fixed

- Install from macOS with the bash it ships with.

## [0.2.0] - 2026-11-29

### Added

- Deliver the installer as a tar archive with the install script, its configuration, the values files and the docs.

### Changed

- This release aggregates all changes from release candidate 0.2.0-rc.1.

## [0.2.0-rc.1] - 2026-11-29

### Added

- Deliver the installer as a tar archive with the install script, its configuration, the values files and the docs.

## [0.1.0] - 2026-11-28

### Added

- Install Mimir, Loki, Tempo and Grafana as one multi-tenant platform, with all data in object storage.
- Install the platform and its prerequisites with `setup/scripts/install.sh`, configured in `setup/config/config.env`.
- Store metrics, logs and traces in AWS S3, an S3-compatible store or Azure Blob Storage, selected with `global.objectStorage.backend`.
- Access object storage with a credentials Secret, IRSA or the instance role.
- Run Garage or Azurite as the object store in the cluster with `localObjectStorage.enabled`.
- Size the platform for a laptop with the local profile.
- Configure Grafana organizations, datasources, dashboards, Alertmanager configs and agent credentials as Kubernetes resources.
- Give Grafana's default organization the platform's datasources.
- Store Grafana's users, dashboards and alert rules in a PostgreSQL database run by CloudNativePG.
- Back up Grafana's database to object storage on the `s3` backend.
- Serve Grafana over HTTPS through your Gateway.
- Route alerts with Mimir Alertmanager, with a default config for `global.tenant`.
- Deliver Loki alerts to Mimir Alertmanager.
- Store Loki recording rule results in Mimir.
- Keep accepting Loki log writes while one write pod restarts.
- Push metrics, logs and traces through the agent write routes with AgentCredentials.
- Read and write metrics, logs and traces from outside the cluster through the Observability Platform API, with JWTs from your OIDC issuer.

[Unreleased]: https://github.com/giantswarm/observability-platform/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/giantswarm/observability-platform/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/giantswarm/observability-platform/compare/v0.2.0-rc.1...v0.2.0
[0.2.0-rc.1]: https://github.com/giantswarm/observability-platform/compare/v0.1.0...v0.2.0-rc.1
[0.1.0]: https://github.com/giantswarm/observability-platform/releases/tag/v0.1.0
