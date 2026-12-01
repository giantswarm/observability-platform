#!/usr/bin/env bash
# Runs setup/scripts/install.sh against the stub kubectl and helm in tests/installer/bin,
# once with every toggle on and once with setup/config/config.env, and checks the calls.
# Run it from the repository root. INSTALLER_BASH names the bash that runs install.sh.
set -euo pipefail

INSTALLER_BASH=${INSTALLER_BASH:-bash}
PATH=$PWD/tests/installer/bin:$PATH
INSTALLER_TEST_LOG=$(mktemp)
export PATH INSTALLER_TEST_LOG
# The runs write setup/config/.keys: move a developer's aside and restore it at the end.
KEYS_BACKUP=$(mktemp -d)
if [ -d setup/config/.keys ]; then mv setup/config/.keys "$KEYS_BACKUP/"; fi
trap 'rm -rf "$INSTALLER_TEST_LOG" setup/config/.keys
if [ -d "$KEYS_BACKUP/.keys" ]; then mv "$KEYS_BACKUP/.keys" setup/config/; fi
rm -rf "$KEYS_BACKUP"' EXIT

# The default run takes config.env only.
unset INSTALL_ENVOY_GATEWAY CREATE_GATEWAY INSTALL_CERT_MANAGER DEPLOY_JWT_ISSUER \
  CREATE_TLS_SECRET INSTALL_CNPG CREATE_GRAFANA_SECRET_KEY INSTALL_PLUGIN_BARMAN_CLOUD \
  USE_LOCAL_PROFILE GATEWAY_OVERLAY KUBE_CONTEXT LOCAL_CONFIG ATS_CHART_PATH

"$INSTALLER_BASH" --version | head -1

# check NAME [!]PATTERN...: fails when the log misses a PATTERN, or holds a !PATTERN.
check() {
  name=$1
  shift
  for pattern in "$@"; do
    case "$pattern" in
      !*) ! grep -qF -- "${pattern#!}" "$INSTALLER_TEST_LOG" && continue ;;
      *) grep -qF -- "$pattern" "$INSTALLER_TEST_LOG" && continue ;;
    esac
    echo "FAIL $name: the calls do not match '$pattern'. The calls:" >&2
    cat "$INSTALLER_TEST_LOG" >&2
    exit 1
  done
  echo "PASS $name"
}

echo "--- all toggles on"
: >"$INSTALLER_TEST_LOG"
INSTALL_ENVOY_GATEWAY=true CREATE_GATEWAY=true INSTALL_CERT_MANAGER=true \
  DEPLOY_JWT_ISSUER=true CREATE_TLS_SECRET=true INSTALL_CNPG=true \
  CREATE_GRAFANA_SECRET_KEY=true INSTALL_PLUGIN_BARMAN_CLOUD=true USE_LOCAL_PROFILE=true \
  GATEWAY_OVERLAY=kind KUBE_CONTEXT=stub \
  "$INSTALLER_BASH" setup/scripts/install.sh helm/observability-platform
check "all toggles on" \
  'upgrade --install eg' \
  'upgrade --install cert-manager' \
  'upgrade --install observability-operator' \
  'upgrade --install cloudnative-pg' \
  'upgrade --install plugin-barman-cloud' \
  'upgrade --install observability-platform' \
  'apply -k' \
  'create secret generic grafana-secret-key' \
  '--kube-context stub'

echo "--- default config"
: >"$INSTALLER_TEST_LOG"
"$INSTALLER_BASH" setup/scripts/install.sh helm/observability-platform
check "default config" \
  'upgrade --install observability-operator' \
  'upgrade --install cloudnative-pg' \
  'upgrade --install observability-platform' \
  '!upgrade --install eg'
