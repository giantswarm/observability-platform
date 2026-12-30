#Requires -Version 5.1
# Installs the platform and the prerequisites setup\config\config.env turns on.
# Run it from this folder, the one that holds setup\ and values\.
#
#   powershell -ExecutionPolicy Bypass -File setup\scripts\install.ps1 [<chart>]
#
# <chart> is the chart directory, a packaged .tgz or an OCI reference. Unset,
# ATS_CHART_PATH applies, then PLATFORM_CHART.
#
# LOCAL_CONFIG names the config file. Unset, setup\config\config.env applies.
# A variable set in the environment wins over the config file. With ATS_CHART_PATH set,
# every toggle is on.
#
# With ATS_CHART_PATH set, it writes .env.verify. It does not apply agentcredentials.yaml.

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# kubectl reads UTF-8. The pipes to `kubectl apply -f -` use it too.
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$ScriptArgs = @($args)

# Giant Swarm's OCI registry for Helm charts. Every release comes from it, except the
# Platform chart.
$Registry = 'oci://gsoci.azurecr.io/charts/giantswarm'
# This script's directory, setup\scripts, and the setup files in setup\config.
$Dir = $PSScriptRoot
$Root = (Resolve-Path -LiteralPath (Join-Path $Dir '../..')).ProviderPath
$ConfigDir = Join-Path $Root 'setup/config'
if ($env:LOCAL_CONFIG) { $Config = $env:LOCAL_CONFIG } else { $Config = Join-Path $ConfigDir 'config.env' }
# The operator's values and the chart's name services in this namespace. See
# values/observability-operator.yaml.
$Namespace = 'monitoring'

$Toggles = @('INSTALL_ENVOY_GATEWAY', 'CREATE_GATEWAY', 'INSTALL_CERT_MANAGER', 'DEPLOY_JWT_ISSUER',
  'CREATE_TLS_SECRET', 'INSTALL_CNPG', 'CREATE_GRAFANA_SECRET_KEY', 'INSTALL_PLUGIN_BARMAN_CLOUD',
  'USE_LOCAL_PROFILE')
$Settings = $Toggles + @('KUBE_CONTEXT', 'GATEWAY_OVERLAY', 'LOCAL_BACKEND', 'PLATFORM_CHART',
  'PLATFORM_CHART_VERSION', 'PLATFORM_VALUES', 'ENVOY_GATEWAY_VERSION', 'CERT_MANAGER_VERSION',
  'OPERATOR_VERSION', 'CNPG_VERSION', 'PLUGIN_BARMAN_CLOUD_VERSION')

function Write-Log([string]$Message) {
  Write-Host ''
  Write-Host "==> $Message"
}

function Fail([string]$Message) {
  [Console]::Error.WriteLine("error: $Message")
  exit 1
}

# Invoke-Tool CMD ARGS [INPUT]: runs CMD with ARGS, with INPUT on stdin when given, and
# exits with its code when it fails. Its output is the command's stdout.
function Invoke-Tool([string]$Cmd, [string[]]$ToolArgs, [object[]]$InputLines) {
  # Continue: Windows PowerShell 5.1 turns native stderr into error records when the
  # caller redirects stderr, and Stop would make the first one fatal. The exit code decides.
  $ErrorActionPreference = 'Continue'
  # -1 stays when the command does not start.
  $global:LASTEXITCODE = -1
  if ($null -ne $InputLines) {
    $InputLines | & $Cmd @ToolArgs
  } else {
    & $Cmd @ToolArgs
  }
  $code = $LASTEXITCODE
  if ($code -ne 0) {
    # The arguments stay out of the message: one of them can be a secret.
    [Console]::Error.WriteLine("error: $Cmd failed with exit code $code")
    if ($code -lt 1) { $code = 1 }
    exit $code
  }
}

# Test-Tool CMD ARGS [-Quiet]: true when CMD with ARGS exits with 0. It discards stdout,
# and stderr too with -Quiet.
function Test-Tool([string]$Cmd, [string[]]$ToolArgs, [switch]$Quiet) {
  # Continue: in Windows PowerShell 5.1, `2>$null` on a native command turns stderr into
  # error records, and Stop would make the first one fatal.
  $ErrorActionPreference = 'Continue'
  $global:LASTEXITCODE = -1
  if ($Quiet) {
    $null = & $Cmd @ToolArgs 2>$null
  } else {
    $null = & $Cmd @ToolArgs
  }
  return ($LASTEXITCODE -eq 0)
}

if (-not (Test-Path -LiteralPath $Config -PathType Leaf)) { Fail "config file $Config not found" }
# The environment wins: read the config, then take what the environment sets. As in bash,
# a line can start with `export `, a value in matching quotes loses them, an unquoted value
# loses a ` #` comment, and $NAME and ${NAME} expand outside single quotes.
$S = @{}

# Expand-Value TEXT: TEXT with $NAME and ${NAME} replaced by the value of NAME, from the
# config read so far or the environment. HOME falls back to USERPROFILE. An unset NAME
# expands to empty.
function Expand-Value([string]$Text) {
  return [regex]::Replace($Text, '\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))', {
      param($m)
      $name = $m.Groups[1].Value + $m.Groups[2].Value
      if ($S.ContainsKey($name)) { return [string]$S[$name] }
      $value = [Environment]::GetEnvironmentVariable($name)
      if ($null -eq $value -and $name -ceq 'HOME') { $value = $env:USERPROFILE }
      return [string]$value
    })
}

foreach ($line in Get-Content -LiteralPath $Config -Encoding UTF8) {
  if ($line -match '^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$') {
    $name = $Matches[1]
    $raw = $Matches[2]
    if ($raw.Trim() -match "^'([^']*)'(\s+#.*)?$") {
      $S[$name] = $Matches[1]
    } elseif ($raw.Trim() -match '^"([^"]*)"(\s+#.*)?$') {
      $S[$name] = Expand-Value $Matches[1]
    } else {
      $S[$name] = Expand-Value (($raw -replace '\s#.*$', '').Trim())
    }
  }
}
foreach ($name in $Settings) {
  $value = [Environment]::GetEnvironmentVariable($name)
  if ($null -ne $value) { $S[$name] = $value }
}

# Setting NAME: the value of NAME, empty when unset.
function Setting([string]$Name) {
  $value = $S[$Name]
  if ($null -eq $value) { return '' }
  return [string]$value
}

$Ats = $false
if ($ScriptArgs.Count -eq 0 -and $env:ATS_CHART_PATH) {
  $Ats = $true
  foreach ($toggle in $Toggles) { $S[$toggle] = 'true' }
}

# Enabled NAME: true when the toggle NAME is `true`. Anything but `true` or `false` fails.
function Enabled([string]$Name) {
  $value = Setting $Name
  if ($value -ceq 'true') { return $true }
  if ($value -ceq 'false') { return $false }
  Fail "$Name must be true or false, not '$value'"
}

foreach ($toggle in $Toggles) { $null = Enabled $toggle }
$GatewayOverlay = Setting 'GATEWAY_OVERLAY'
if (@('kind', 'base') -cnotcontains $GatewayOverlay) {
  Fail "GATEWAY_OVERLAY must be kind or base, not '$GatewayOverlay'"
}
$LocalBackend = Setting 'LOCAL_BACKEND'
if (@('s3', 'azure') -cnotcontains $LocalBackend) {
  Fail "LOCAL_BACKEND must be s3 or azure, not '$LocalBackend'"
}

$KubeContext = Setting 'KUBE_CONTEXT'
$Kube = @()
$Helm = @()
if ($KubeContext) {
  $Kube = @('--context', $KubeContext)
  $Helm = @('--kube-context', $KubeContext)
}
if ($KubeContext) {
  $Context = $KubeContext
} else {
  $Context = (@(Invoke-Tool 'kubectl' ($Kube + @('config', 'current-context'))) -join "`n").Trim()
}

# Test-Crd NAME: true when the cluster serves the CRD NAME.
function Test-Crd([string]$Name) {
  return (Test-Tool 'kubectl' ($Kube + @('get', 'crd', $Name)) -Quiet)
}

# Test-FileMatch FILE PATTERN: true when a line of FILE matches PATTERN, case-sensitive.
function Test-FileMatch([string]$File, [string]$Pattern) {
  foreach ($line in Get-Content -LiteralPath $File -Encoding UTF8) {
    if ($line -cmatch $Pattern) { return $true }
  }
  return $false
}

# The Platform chart's values files, in order. Relative paths are relative to this
# folder.
$PlatformValues = Setting 'PLATFORM_VALUES'
if (-not $PlatformValues) { $PlatformValues = 'values/observability-platform.yaml' }
$ValuesFiles = @($PlatformValues -split '\s+' | Where-Object { $_ })
if ($ValuesFiles.Count -eq 0) { Fail 'PLATFORM_VALUES names no values file' }
for ($i = 0; $i -lt $ValuesFiles.Count; $i++) {
  if (-not [System.IO.Path]::IsPathRooted($ValuesFiles[$i])) {
    $ValuesFiles[$i] = Join-Path $Root $ValuesFiles[$i]
  }
  if (-not (Test-Path -LiteralPath $ValuesFiles[$i] -PathType Leaf)) {
    Fail "values file $($ValuesFiles[$i]) not found"
  }
}

# Get-LastWith PATTERN: the last values file with a line matching PATTERN, the one whose
# setting wins. Empty when none has one.
function Get-LastWith([string]$Pattern) {
  $found = ''
  foreach ($file in $ValuesFiles) {
    if (Test-FileMatch $file $Pattern) { $found = $file }
  }
  return $found
}

# Get-PostgresqlClusterEnabled FILE: the value of the first `enabled:` inside the first
# `postgresqlCluster:` block of FILE, empty when there is none. A block ends at the first
# line indented no deeper than its key.
function Get-PostgresqlClusterEnabled([string]$File) {
  $block = 0
  foreach ($line in Get-Content -LiteralPath $File -Encoding UTF8) {
    if ($line -cmatch '^\s*#' -or $line -cmatch '^\s*$') { continue }
    # The column of the first character that is not a space, from 1.
    $indent = $line.Length - $line.TrimStart(' ').Length + 1
    if ($block -and $indent -le $block) { $block = 0 }
    if ($line -cmatch '^\s*postgresqlCluster:\s*$') { $block = $indent; continue }
    if ($block -and $line -cmatch '^\s*enabled:\s*') {
      return ($line -creplace '^\s*enabled:\s*', '')
    }
  }
  return ''
}

# Test-GrafanaOnPostgresql: false when the last values file that sets
# grafana.postgresqlCluster.enabled sets it to false, for Grafana on SQLite.
function Test-GrafanaOnPostgresql {
  $setting = $true
  foreach ($file in $ValuesFiles) {
    $value = Get-PostgresqlClusterEnabled $file
    if ($value -ceq 'false') { $setting = $false }
    if ($value -ceq 'true') { $setting = $true }
  }
  return $setting
}

# --- Checks, before anything changes -------------------------------------------

foreach ($tool in @('kubectl', 'helm')) {
  if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { Fail "$tool not found" }
}
if (-not (Test-Tool 'kubectl' ($Kube + @('cluster-info')))) {
  Fail "cannot reach the cluster of context $Context"
}

if ((Enabled 'CREATE_TLS_SECRET') -and -not (Enabled 'DEPLOY_JWT_ISSUER')) {
  Fail "CREATE_TLS_SECRET=true needs DEPLOY_JWT_ISSUER=true: the issuer's signer generates the certificate"
}
if ((Enabled 'CREATE_GATEWAY') -and -not (Enabled 'INSTALL_ENVOY_GATEWAY') `
    -and -not (Test-Crd 'envoyproxies.gateway.envoyproxy.io')) {
  Fail 'CREATE_GATEWAY=true needs Envoy Gateway: set INSTALL_ENVOY_GATEWAY=true or install it first'
}
if ((Enabled 'INSTALL_PLUGIN_BARMAN_CLOUD') -and -not (Enabled 'INSTALL_CERT_MANAGER') `
    -and -not (Test-Crd 'certificates.cert-manager.io')) {
  Fail 'INSTALL_PLUGIN_BARMAN_CLOUD=true needs cert-manager: set INSTALL_CERT_MANAGER=true or install it first'
}
# Grafana on PostgreSQL needs the CNPG operator and its secret key. The chart's render
# checks catch both too, but only after every release above it is installed.
if (Test-GrafanaOnPostgresql) {
  if (-not (Enabled 'INSTALL_CNPG') -and -not (Test-Crd 'clusters.postgresql.cnpg.io')) {
    Fail 'INSTALL_CNPG=false needs a CNPG operator: set INSTALL_CNPG=true or install it first'
  }
  if (-not (Enabled 'CREATE_GRAFANA_SECRET_KEY') `
      -and -not (Test-Tool 'kubectl' ($Kube + @('get', 'secret', 'grafana-secret-key', '-n', $Namespace)) -Quiet)) {
    Fail "CREATE_GRAFANA_SECRET_KEY=false needs the Secret grafana-secret-key in ${Namespace}: create it first"
  }
}

$Chart = ''
if ($ScriptArgs.Count -gt 0 -and $ScriptArgs[0]) {
  $Chart = [string]$ScriptArgs[0]
} elseif ($env:ATS_CHART_PATH) {
  $Chart = $env:ATS_CHART_PATH
} else {
  $Chart = Setting 'PLATFORM_CHART'
}
$IsOci = $Chart.StartsWith('oci://')
if (-not $IsOci -and -not [System.IO.Path]::IsPathRooted($Chart)) {
  if (-not ($Chart -and (Test-Path -LiteralPath $Chart))) {
    $Chart = [System.IO.Path]::Combine($Root, $Chart)
  }
}

$ChartVersion = Setting 'PLATFORM_CHART_VERSION'
$VersionArgs = @()
if ($ChartVersion) { $VersionArgs = @('--version', $ChartVersion) }

# A registry chart must be readable before anything is installed: the private registry
# needs a login.
if ($IsOci) {
  $ChartHost = $Chart.Substring('oci://'.Length).Split('/')[0]
  if (-not (Test-Tool 'helm' ($Helm + @('show', 'chart', $Chart) + $VersionArgs))) {
    $shown = $Chart
    if ($ChartVersion) { $shown = "$Chart $ChartVersion" }
    Fail ("cannot read ${shown}: run ``helm registry login $ChartHost``, or check the version")
  }
}

# Get-VersionArgs VERSION: `--version VERSION`, or nothing when VERSION is empty. Windows
# PowerShell 5.1 drops an empty argument, which would leave a bare --version.
function Get-VersionArgs([string]$Version) {
  if ($Version) { return @('--version', $Version) }
}

# --- Gateway and certificates --------------------------------------------------

# --force-conflicts: with ATS_CHART_PATH set, the cluster can already serve Gateway API and
# Prometheus Operator CRDs from another field manager. The CRDs of the Envoy Gateway chart
# and of this chart take over their fields.
$Force = @()
if ($Ats) { $Force = @('--force-conflicts') }

# Invoke-Apply ARGS: runs `kubectl ARGS`, which prints a manifest, and applies the
# manifest.
function Invoke-Apply([string[]]$CreateArgs) {
  $manifest = @(Invoke-Tool 'kubectl' ($Kube + $CreateArgs))
  Invoke-Tool 'kubectl' ($Kube + @('apply', '-f', '-')) $manifest
}

if (Enabled 'INSTALL_ENVOY_GATEWAY') {
  $version = Setting 'ENVOY_GATEWAY_VERSION'
  Write-Log "Installing Envoy Gateway $version"
  Invoke-Tool 'helm' ($Helm + @('upgrade', '--install', 'eg', 'oci://docker.io/envoyproxy/gateway-helm') +
      @(Get-VersionArgs $version) + $Force + @('--namespace', 'envoy-gateway-system', '--create-namespace',
      '--wait', '--timeout', '10m'))
}

# After Envoy Gateway: cert-manager detects the Gateway API CRDs at start-up only.
# --enable-gateway-api only while the cluster serves them: without them, cert-manager
# crashloops.
if (Enabled 'INSTALL_CERT_MANAGER') {
  $version = Setting 'CERT_MANAGER_VERSION'
  Write-Log "Installing cert-manager $version"
  $certManagerArgs = @()
  if (Test-Crd 'gateways.gateway.networking.k8s.io') {
    $certManagerArgs = @('--set', 'extraArgs={--enable-gateway-api}')
  }
  Invoke-Tool 'helm' ($Helm + @('upgrade', '--install', 'cert-manager', 'oci://quay.io/jetstack/charts/cert-manager') +
      @(Get-VersionArgs $version) + @('--namespace', 'cert-manager', '--create-namespace',
      '--set', 'crds.enabled=true') + $certManagerArgs + @('--wait', '--timeout', '10m'))
}

# The signer generates the JWT signing key and the Gateway certificate. See jwks.yaml.
if (Enabled 'DEPLOY_JWT_ISSUER') {
  Write-Log 'Deploying the local JWT issuer'
  Invoke-Apply @('create', 'namespace', 'jwt-issuer', '--dry-run=client', '-o', 'yaml')
  Invoke-Apply @('create', 'configmap', 'local-scripts', '-n', 'jwt-issuer',
    "--from-file=$(Join-Path $Dir 'jwt.sh')", "--from-file=$(Join-Path $Dir 'tls.sh')",
    '--dry-run=client', '-o', 'yaml')
  Invoke-Tool 'kubectl' ($Kube + @('apply', '-f', (Join-Path $ConfigDir 'jwks.yaml')))
  Invoke-Tool 'kubectl' ($Kube + @('rollout', 'status', 'deployment/jwks', '-n', 'jwt-issuer', '--timeout', '5m'))
}

# Write-Pem FILE LINES: writes LINES to FILE as UTF-8 without a BOM, with LF line ends.
# A BOM corrupts the PEM.
function Write-Pem([string]$File, [object[]]$Lines) {
  $text = ''
  if ($Lines.Count -gt 0) { $text = ($Lines -join "`n") + "`n" }
  [System.IO.File]::WriteAllText($File, $text, (New-Object System.Text.UTF8Encoding($false)))
}

if (Enabled 'CREATE_TLS_SECRET') {
  Write-Log 'Creating the self-signed Gateway certificate'
  $keysDir = Join-Path $ConfigDir '.keys'
  $null = New-Item -ItemType Directory -Force -Path $keysDir
  $crt = Join-Path $keysDir 'tls.crt'
  Write-Pem $crt @(Invoke-Tool 'kubectl' ($Kube + @('exec', '-n', 'jwt-issuer', 'deploy/jwks', '-c', 'signer',
        '--', 'cat', '/keys/tls.crt')))
  $key = [System.IO.Path]::GetTempFileName()
  try {
    Write-Pem $key @(Invoke-Tool 'kubectl' ($Kube + @('exec', '-n', 'jwt-issuer', 'deploy/jwks', '-c', 'signer',
          '--', 'cat', '/keys/tls.key')))
    Invoke-Apply @('create', 'namespace', 'envoy-gateway-system', '--dry-run=client', '-o', 'yaml')
    Invoke-Apply @('create', 'secret', 'tls', 'local-https-tls', '-n', 'envoy-gateway-system',
      "--cert=$crt", "--key=$key", '--dry-run=client', '-o', 'yaml')
  } finally {
    Remove-Item -LiteralPath $key -Force -ErrorAction SilentlyContinue
  }
}

if (Enabled 'CREATE_GATEWAY') {
  Write-Log "Creating the Gateway ($GatewayOverlay)"
  Invoke-Tool 'kubectl' ($Kube + @('apply', '-k', (Join-Path (Join-Path $ConfigDir 'envoy-gateway') $GatewayOverlay)))
}

# --- Operators -----------------------------------------------------------------

$version = Setting 'OPERATOR_VERSION'
Write-Log "Installing the observability-operator $version"
Invoke-Tool 'helm' ($Helm + @('upgrade', '--install', 'observability-operator', "$Registry/observability-operator") +
    @(Get-VersionArgs $version) + @(
    '--namespace', $Namespace, '--create-namespace',
    '--values', (Join-Path $Root 'values/observability-operator.yaml'), '--wait', '--timeout', '5m'))

if (Enabled 'INSTALL_CNPG') {
  $version = Setting 'CNPG_VERSION'
  Write-Log "Installing the CloudNativePG operator $version"
  Invoke-Tool 'helm' ($Helm + @('upgrade', '--install', 'cloudnative-pg', "$Registry/cloudnative-pg") +
      @(Get-VersionArgs $version) + @(
      '--namespace', $Namespace, '--create-namespace',
      '--values', (Join-Path $Root 'values/cloudnative-pg.yaml'), '--wait', '--timeout', '5m'))
}

if (Enabled 'INSTALL_PLUGIN_BARMAN_CLOUD') {
  $version = Setting 'PLUGIN_BARMAN_CLOUD_VERSION'
  Write-Log "Installing the barman-cloud plugin $version"
  Invoke-Tool 'helm' ($Helm + @('upgrade', '--install', 'plugin-barman-cloud', "$Registry/plugin-barman-cloud") +
      @(Get-VersionArgs $version) + @(
      '--namespace', $Namespace, '--create-namespace',
      '--values', (Join-Path $Root 'values/plugin-barman-cloud.yaml'), '--wait', '--timeout', '5m'))
}

# Never replaced: changing the key makes the secrets Grafana stored unreadable.
if ((Enabled 'CREATE_GRAFANA_SECRET_KEY') `
    -and -not (Test-Tool 'kubectl' ($Kube + @('get', 'secret', 'grafana-secret-key', '-n', $Namespace)) -Quiet)) {
  Write-Log "Creating Grafana's secret key"
  $bytes = New-Object byte[] 32
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
  $secretKey = -join ($bytes | ForEach-Object { $_.ToString('x2') })
  Invoke-Tool 'kubectl' ($Kube + @('create', 'secret', 'generic', 'grafana-secret-key', '-n', $Namespace,
      "--from-literal=secret-key=$secretKey"))
}

# --- Platform ------------------------------------------------------------------

# The local profile: small sizing and a store in the cluster, under the platform values.
$Values = @()
$Overrides = @()
if (Enabled 'USE_LOCAL_PROFILE') {
  $Values = @('--values', (Join-Path $Root 'helm/observability-platform/values-local.yaml'))
  if ($LocalBackend -ceq 'azure') {
    # Backups support the s3 backend only.
    $Overrides += @('--set', 'global.objectStorage.backend=azure',
      '--set', 'grafana.postgresqlCluster.backup.enabled=false')
  }
}
foreach ($file in $ValuesFiles) {
  $Values += @('--values', $file)
}

# The platform values turn on the features below. Turn off the ones whose
# prerequisites are missing, so the chart's render checks pass.
if (-not (Test-Crd 'objectstores.barmancloud.cnpg.io')) {
  [Console]::Error.WriteLine("note: the cluster serves no barman-cloud ObjectStore CRD. Grafana's backups stay off.")
  $Overrides += @('--set', 'grafana.postgresqlCluster.backup.enabled=false')
}
# Grafana's route, the agent write routes and the external API need Envoy Gateway.
if (-not (Test-Crd 'securitypolicies.gateway.envoyproxy.io')) {
  [Console]::Error.WriteLine("note: the cluster serves no Envoy Gateway CRDs. Grafana's route, the agent write routes and the external API, with its AgentCredential write routes, stay off.")
  $Overrides += @('--set', 'grafana.grafana.route.main.enabled=false',
    '--set', 'mimir.routes.gateway.enabled=false', '--set', 'loki.gatewayRoute.enabled=false',
    '--set', 'tempo.routes.https.enabled=false', '--set', 'tempo.routes.grpc.enabled=false',
    '--set', 'observabilityPlatformApi.enabled=false')
} elseif (-not (Enabled 'DEPLOY_JWT_ISSUER')) {
  # The last file that lists JWT providers sets them: lists replace, they don't merge.
  $providers = Get-LastWith '^\s*providers:'
  if ($providers -and (Test-FileMatch $providers 'jwks.jwt-issuer.svc')) {
    [Console]::Error.WriteLine("note: DEPLOY_JWT_ISSUER=false and $providers trusts the local issuer. The external API stays off, and with it its AgentCredential write routes on observability-basicauth.<domain>.")
    $Overrides += @('--set', 'observabilityPlatformApi.enabled=false')
  }
}

Write-Log 'Installing the Observability Platform'
# A directory needs its subcharts. A registry chart takes PLATFORM_CHART_VERSION, or its
# latest release when that's empty.
$ChartArgs = @()
if ($IsOci) {
  $ChartArgs = $VersionArgs
} elseif (Test-Path -LiteralPath $Chart -PathType Container) {
  Invoke-Tool 'helm' ($Helm + @('dependency', 'update', $Chart))
}
Invoke-Tool 'helm' ($Helm + @('upgrade', '--install', 'observability-platform', $Chart) + $ChartArgs +
  @('--namespace', $Namespace, '--create-namespace') + $Force + $Values + $Overrides)

$CaBundle = Join-Path (Join-Path $ConfigDir '.keys') 'tls.crt'
# With ATS_CHART_PATH set: the kind cluster maps the Envoy Gateway `https` NodePort to
# 127.0.0.1:8443.
if ($Ats) {
  $verify = @(
    "KUBE_CONTEXT=$Context"
    "OBS_TOKEN_COMMAND=kubectl --context $Context exec -n jwt-issuer deploy/jwks -c signer -- /scripts/jwt.sh token"
    'OBS_GATEWAY_ADDRESS=127.0.0.1:8443'
    "OBS_CA_BUNDLE=$CaBundle"
  )
  [System.IO.File]::WriteAllText((Join-Path $Root '.env.verify'), (($verify -join "`n") + "`n"),
    (New-Object System.Text.UTF8Encoding($false)))
}

$AgentCredentials = Join-Path $ConfigDir 'agentcredentials.yaml'
Write-Host @"

Done. Watch the pods start, which takes a few minutes:

  kubectl --context $Context get pods -n $Namespace

To push data from agents, create AgentCredentials. Examples, one per backend:

  kubectl --context $Context apply -f $AgentCredentials
"@
