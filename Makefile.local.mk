##@ Local

SCRIPTS := setup/scripts
CONFIG := setup/config
KUBECTL := kubectl --context kind-kind
HELM := helm --kube-context kind-kind
# app-test-suite image `make local-ats` runs. Keep in step with .circleci/custom.yml.
ATS_VERSION := 1.1.0
# Object storage backend of the local setup: `s3` runs Garage, `azure` runs Azurite.
LOCAL_BACKEND ?= s3
# Toggles of setup/config/config.env that `make local-up` turns on: the whole local setup.
LOCAL_TOGGLES := INSTALL_ENVOY_GATEWAY=true CREATE_GATEWAY=true INSTALL_CERT_MANAGER=true \
  DEPLOY_JWT_ISSUER=true CREATE_TLS_SECRET=true INSTALL_CNPG=true CREATE_GRAFANA_SECRET_KEY=true \
  INSTALL_PLUGIN_BARMAN_CLOUD=true USE_LOCAL_PROFILE=true GATEWAY_OVERLAY=kind
# Markers `make verify` selects.
VERIFY_MARKERS ?= smoke or verify

.PHONY: local-up local-ats local-token local-down verify verify-health installer

local-up: ## Create a kind cluster running the chart and the external API. LOCAL_BACKEND=azure runs Azurite.
	kind create cluster --config .ats/kind-config.yaml
	$(LOCAL_TOGGLES) KUBE_CONTEXT=kind-kind LOCAL_BACKEND=$(LOCAL_BACKEND) $(SCRIPTS)/install.sh helm/observability-platform
	# One AgentCredential per backend, for the agent write routes. install.sh leaves them out.
	$(KUBECTL) apply -f $(CONFIG)/agentcredentials.yaml
	# The target of `make verify`. kind maps the Envoy Gateway `https` NodePort to 127.0.0.1:8443.
	printf '%s\n' 'KUBE_CONTEXT=kind-kind' \
	  'OBS_TOKEN_COMMAND=$(KUBECTL) exec -n jwt-issuer deploy/jwks -c signer -- /scripts/jwt.sh token' \
	  'OBS_GATEWAY_ADDRESS=127.0.0.1:8443' "OBS_CA_BUNDLE=$$(pwd)/$(CONFIG)/.keys/tls.crt" > .env.verify

local-ats: ## Run the app-test-suite smoke test on a new kind cluster `ats`, as CI does. Needs ports 8080 and 8443 free.
	rm -rf build
	helm dependency update helm/observability-platform
	helm package helm/observability-platform --destination build
	kind create cluster --name ats --config .ats/kind-config.yaml --kubeconfig build/kube.config
	# The run writes its target file to build/.env.verify. The target file of `make local-up` stays.
	touch build/.env.verify
	docker run --rm -e USE_UID=$$(id -u) -e USE_GID=$$(id -g) -v $$(pwd):/ats/workdir --network host \
	  -v $$(pwd)/build/.env.verify:/ats/workdir/.env.verify \
	  gsoci.azurecr.io/giantswarm/app-test-suite:$(ATS_VERSION) \
	  --chart-file $$(ls build/observability-platform-*.tgz) --cluster-kubeconfig build/kube.config \
	  --cluster-type kind; \
	  status=$$?; kind delete cluster --name ats; exit $$status

local-token: ## Print a JWT for the external API, valid for one hour.
	@$(KUBECTL) exec -n jwt-issuer deploy/jwks -c signer -- /scripts/jwt.sh token

local-down: ## Delete the kind cluster, the local certificate and the target file.
	kind delete cluster
	rm -rf $(CONFIG)/.keys .env.verify

##@ Verification

verify: ## Verify the platform the inputs or .env.verify name. VERIFY_MARKERS selects the checks.
	cd tests/ats && uv run pytest -m "$(VERIFY_MARKERS)" -v -rs --tb=short

verify-health: ## Run the read-only health checks against the platform the inputs or .env.verify name. Needs no external API.
	cd tests/ats && uv run pytest -m health -v -rs --tb=short

##@ Installer

# The installer archive holds what install.sh needs, without the repository: the scripts,
# their config, the values files, the local profile and the docs, without docs/LOCAL_DEV.md. Its config.env pins
# PLATFORM_CHART_VERSION to the chart version of this tree.
INSTALLER_VERSION ?= $(shell sed -n 's/^version: //p' helm/observability-platform/Chart.yaml)
INSTALLER_NAME = observability-platform-installer-$(INSTALLER_VERSION)
INSTALLER_FILES := README.md LICENSE CHANGELOG.md DCO SECURITY.md docs setup values \
  helm/observability-platform/values-local.yaml ':!docs/LOCAL_DEV.md'
# A release candidate installer points PLATFORM_CHART at charts/giantswarm/rc, where CI
# pushes release candidates, for Giant Swarm only.
INSTALLER_RC_CHART = $(if $(findstring -rc.,$(INSTALLER_VERSION)),-e '/^PLATFORM_CHART=/s|/charts/giantswarm/|/charts/giantswarm/rc/|')

installer: ## Package the install script, its config, the values and the docs into build/observability-platform-installer-<version>.tar.gz.
	rm -rf build/$(INSTALLER_NAME) build/$(INSTALLER_NAME).tar.gz
	mkdir -p build/$(INSTALLER_NAME)
	# Tracked files only: no local keys, no untracked notes.
	git ls-files -z $(INSTALLER_FILES) | tar --null -T - -cf - | tar -xf - -C build/$(INSTALLER_NAME)
	sed -e 's/^PLATFORM_CHART_VERSION=.*/PLATFORM_CHART_VERSION=$(INSTALLER_VERSION)/' $(INSTALLER_RC_CHART) \
	  setup/config/config.env > build/$(INSTALLER_NAME)/setup/config/config.env
	tar -czf build/$(INSTALLER_NAME).tar.gz -C build $(INSTALLER_NAME)
	rm -rf build/$(INSTALLER_NAME)
	@echo "Wrote build/$(INSTALLER_NAME).tar.gz"
