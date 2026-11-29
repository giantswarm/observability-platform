# Runs setup\scripts\install.ps1 against the stub kubectl and helm in tests\installer\bin,
# with every toggle on, with setup\config\config.env and with a config in bash syntax, and
# checks the calls.
# Run it from the repository root. It runs on Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'

Write-Host "PowerShell $($PSVersionTable.PSVersion)"
$env:PATH = "$PWD\tests\installer\bin;$env:PATH"
$env:INSTALLER_TEST_LOG = [IO.Path]::GetTempFileName()
$config = [IO.Path]::GetTempFileName()
# The PowerShell that runs this script runs install.ps1 too, in a child process, the way a
# user runs it.
$shell = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName

$toggles = [ordered]@{
  INSTALL_ENVOY_GATEWAY = 'true'; CREATE_GATEWAY = 'true'; INSTALL_CERT_MANAGER = 'true'
  DEPLOY_JWT_ISSUER = 'true'; CREATE_TLS_SECRET = 'true'; INSTALL_CNPG = 'true'
  CREATE_GRAFANA_SECRET_KEY = 'true'; INSTALL_PLUGIN_BARMAN_CLOUD = 'true'
  USE_LOCAL_PROFILE = 'true'; GATEWAY_OVERLAY = 'kind'; KUBE_CONTEXT = 'stub'
}
# The default run takes config.env only.
foreach ($name in @($toggles.Keys) + @('LOCAL_CONFIG', 'ATS_CHART_PATH')) {
  Remove-Item "Env:$name" -ErrorAction SilentlyContinue
}

# Invoke-Installer NAME EXPECTED UNEXPECTED: runs install.ps1, then fails when the log
# misses an EXPECTED pattern or holds an UNEXPECTED one.
function Invoke-Installer([string]$Name, [string[]]$Expected, [string[]]$Unexpected) {
  Write-Host "--- $Name"
  Clear-Content $env:INSTALLER_TEST_LOG
  # Native stderr must not stop this script: install.ps1 prints notes there.
  $ErrorActionPreference = 'Continue'
  & $shell -NoProfile -ExecutionPolicy Bypass -File setup\scripts\install.ps1 helm/observability-platform
  $code = $LASTEXITCODE
  $ErrorActionPreference = 'Stop'
  $failure = $null
  if ($code -ne 0) { $failure = "install.ps1 exited with $code" }
  foreach ($pattern in $Expected) {
    if (-not $failure -and -not (Select-String -Path $env:INSTALLER_TEST_LOG -SimpleMatch -Quiet -Pattern $pattern)) {
      $failure = "the calls do not match '$pattern'"
    }
  }
  foreach ($pattern in $Unexpected) {
    if (-not $failure -and (Select-String -Path $env:INSTALLER_TEST_LOG -SimpleMatch -Quiet -Pattern $pattern)) {
      $failure = "the calls match '$pattern'"
    }
  }
  if ($failure) {
    Write-Host "FAIL ${Name}: $failure. The calls:"
    Get-Content $env:INSTALLER_TEST_LOG | Write-Host
    exit 1
  }
  Write-Host "PASS $Name"
}

# The runs write setup\config\.keys: move a developer's aside and restore it at the end.
# Copy-Item and Remove-Item work across volumes.
$keysBackup = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
if (Test-Path setup\config\.keys) {
  Copy-Item setup\config\.keys $keysBackup -Recurse -Force
  Remove-Item setup\config\.keys -Recurse -Force
}

try {
  foreach ($name in $toggles.Keys) { Set-Item "Env:$name" $toggles[$name] }
  Invoke-Installer 'all toggles on' -Expected @(
    'upgrade --install eg'
    'upgrade --install cert-manager'
    'upgrade --install observability-operator'
    'upgrade --install cloudnative-pg'
    'upgrade --install plugin-barman-cloud'
    'upgrade --install observability-platform'
    'apply -k'
    'create secret generic grafana-secret-key'
    '--kube-context stub'
  )

  foreach ($name in $toggles.Keys) { Remove-Item "Env:$name" }
  Invoke-Installer 'default config' -Expected @(
    'upgrade --install observability-operator'
    'upgrade --install cloudnative-pg'
    'upgrade --install observability-platform'
  ) -Unexpected @('upgrade --install eg')

  # The config syntax of bash: `export`, an inline comment, $NAME and ${NAME}. The values
  # file exists only when its path expands.
  $env:INSTALLER_TEST_ROOT = "$PWD"
  Set-Content -LiteralPath $config -Encoding Ascii -Value ((Get-Content setup\config\config.env) + @(
      'export KUBE_CONTEXT=parsed # the context'
      'PLATFORM_VALUES="${INSTALLER_TEST_ROOT}/values$UNSET_NAME/observability-platform.yaml"'
    ))
  $env:LOCAL_CONFIG = $config
  Invoke-Installer 'config syntax' -Expected @('--kube-context parsed') -Unexpected @('the context')
} finally {
  Remove-Item $config -ErrorAction SilentlyContinue
  Remove-Item $env:INSTALLER_TEST_LOG -ErrorAction SilentlyContinue
  Remove-Item setup\config\.keys -Recurse -Force -ErrorAction SilentlyContinue
  if (Test-Path $keysBackup) {
    Copy-Item $keysBackup setup\config\.keys -Recurse -Force
    Remove-Item $keysBackup -Recurse -Force
  }
}
