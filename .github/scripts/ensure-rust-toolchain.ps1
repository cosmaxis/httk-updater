param(
  [string]$HostToolchain = 'stable-aarch64-pc-windows-msvc',
  [string]$Target = 'x86_64-pc-windows-msvc',
  [string[]]$Components = @()
)

$ErrorActionPreference = 'Stop'

if ($env:RUNNER_NAME) {
  $runnerKey = $env:RUNNER_NAME -replace '[^A-Za-z0-9_.-]', '_'
  $rustBase = Join-Path 'C:\ci-rust' $runnerKey
} else {
  $rustBase = [Environment]::GetFolderPath('UserProfile')
}
if (-not $env:CARGO_HOME) { $env:CARGO_HOME = Join-Path $rustBase '.cargo' }
if (-not $env:RUSTUP_HOME) { $env:RUSTUP_HOME = Join-Path $rustBase '.rustup' }

$cargoBin = Join-Path $env:CARGO_HOME 'bin'
$rustupExe = Join-Path $cargoBin 'rustup.exe'

function Test-NativeArm64Rustup($Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
  $hostLine = & $Path show 2>$null | Where-Object { $_ -like 'Default host:*' } | Select-Object -First 1
  return ($hostLine -match '^Default host:\s+aarch64-pc-windows-msvc\s*$')
}

if (-not (Test-NativeArm64Rustup $rustupExe)) {
  New-Item -ItemType Directory -Force $cargoBin | Out-Null
  $init = Join-Path $env:TEMP 'rustup-init-aarch64.exe'
  $downloaded = $false
  foreach ($attempt in 1..3) {
    try {
      Invoke-WebRequest -Uri 'https://win.rustup.rs/aarch64' -OutFile $init -UseBasicParsing -TimeoutSec 120
      $downloaded = $true
      break
    } catch {
      Write-Warning "rustup download attempt $attempt failed: $($_.Exception.Message)"
      if ($attempt -lt 3) { Start-Sleep -Seconds (10 * $attempt) }
    }
  }
  if (-not $downloaded) { throw 'could not download rustup-init' }
  & $init --default-toolchain none --no-modify-path -y | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "rustup-init exit $LASTEXITCODE" }
  if (-not (Test-NativeArm64Rustup $rustupExe)) { throw 'native ARM64 rustup installation did not verify' }
}

Add-Content -LiteralPath $env:GITHUB_ENV -Value "CARGO_HOME=$env:CARGO_HOME"
Add-Content -LiteralPath $env:GITHUB_ENV -Value "RUSTUP_HOME=$env:RUSTUP_HOME"
Add-Content -LiteralPath $env:GITHUB_PATH -Value $cargoBin

$installArgs = @('toolchain', 'install', $HostToolchain, '--target', $Target, '--profile', 'minimal', '--no-self-update')
foreach ($component in $Components) {
  if ($component) { $installArgs += @('--component', $component) }
}

$installed = $false
foreach ($attempt in 1..3) {
  & $rustupExe @installArgs | Out-Host
  if ($LASTEXITCODE -eq 0) {
    $installed = $true
    break
  }
  Write-Warning "rustup toolchain install attempt $attempt failed with exit $LASTEXITCODE"
  if ($attempt -lt 3) { Start-Sleep -Seconds (10 * $attempt) }
}
if (-not $installed) { throw 'rustup toolchain install failed after 3 attempts' }

& $rustupExe default $HostToolchain | Out-Host
if ($LASTEXITCODE -ne 0) { throw "rustup default exit $LASTEXITCODE" }

& $rustupExe run $HostToolchain rustc --version --verbose | Out-Host
if ($LASTEXITCODE -ne 0) { throw "rustc verification exit $LASTEXITCODE" }
