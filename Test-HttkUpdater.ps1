$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'HttkUpdater.psm1') -Force
Add-Type -AssemblyName System.Net.Http
$root = Join-Path ([IO.Path]::GetTempPath()) ('httk-tests-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($root) | Out-Null
$script:passed = 0
$script:failed = 0
function Test-Case($Name, [scriptblock]$Body) {
    try { & $Body; $script:passed++; "PASS $Name" } catch { $script:failed++; "FAIL ${Name}: $($_.Exception.Message)" }
}
function Expect-Throw([scriptblock]$Body) {
    $threw = $false
    try { & $Body | Out-Null } catch { $threw = $true }
    if (-not $threw) { throw 'Expected an error' }
}
function Copy-UniqueConfig([hashtable]$Config) {
    $c = $Config.Clone()
    $suffix = [guid]::NewGuid().ToString('N')
    $install = Join-Path $root "install-$suffix"
    $c.InstallDirectory = $install
    $c.ReleaseIndicatorPath = Join-Path $install 'version.config'
    $c.DataPaths = @((Join-Path $install 'data'))
    $c.WorkDirectory = Join-Path $root "work-$suffix"
    $c.BackupDirectory = Join-Path $root "backup-$suffix"
    $c.RestoreVerificationDirectory = Join-Path $root "restore-$suffix"
    return $c
}
try {
    $config = @{
        InstallDirectory = Join-Path $root 'install'
        WorkDirectory = Join-Path $root 'work'
        BackupDirectory = Join-Path $root 'backup'
        RestoreVerificationDirectory = Join-Path $root 'restore'
        SevenZipPath = Join-Path $root '7z.exe'
        SevenZipSha256 = 'a' * 64
        PublisherThumbprints = @('b' * 40)
        ReleaseIndicatorPath = Join-Path $root 'install\version.txt'
        ReleaseIndicatorVerified = $true
        ProcessNames = @('httk-test-nonexistent')
        DataPaths = @((Join-Path $root 'install\data'))
        MaxArchiveBytes = 1024
        MaxExtractedBytes = 2048
        MaxArchiveEntries = 20
    }
    Test-Case 'launcher parses installed configuration' { $launcher = Join-Path $PSScriptRoot 'HttkLauncher.ps1'; $text = [IO.File]::ReadAllText($launcher); $functionText = $text.Substring($text.IndexOf('function Get-InstalledRelease'), $text.IndexOf('if ($CheckOnly)') - $text.IndexOf('function Get-InstalledRelease')); . ([scriptblock]::Create($functionText)); $p = Join-Path $root 'app.config'; [IO.File]::WriteAllText($p,'<configuration><appSettings><add key="VERSION" value="5.8.4"/></appSettings></configuration>'); if ((Get-InstalledRelease $p) -ne '5.8.4') { throw 'Wrong version' }; [IO.File]::WriteAllText($p,'<configuration><appSettings><add key="VERSION" value="5.8.4"/><add key="VERSION" value="5.8.5"/></appSettings></configuration>'); Expect-Throw { Get-InstalledRelease $p }; [IO.File]::WriteAllText($p,'<!DOCTYPE x [<!ENTITY x SYSTEM "file:///nonexistent">]><configuration/>'); Expect-Throw { Get-InstalledRelease $p } }
    Test-Case 'launcher shows task and saved error without claiming freshness' { $text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'HttkLauncher.ps1')); . ([scriptblock]::Create($text.Substring($text.IndexOf('function Get-InstalledRelease'), $text.IndexOf('if ($CheckOnly)') - $text.IndexOf('function Get-InstalledRelease')))); function Get-ScheduledTask { param($TaskName) if ($TaskName -eq 'HTTK Daily Updater') { [pscustomobject]@{ State='Running'; TaskPath='\' } } else { Write-Error 'not found' -ErrorId 'ObjectNotFound' -ErrorAction Stop } }; function Get-ScheduledTaskInfo { process { [pscustomobject]@{ LastRunTime='yesterday'; LastTaskResult=1 } } }; $p = Join-Path $root 'last-result.json'; [IO.File]::WriteAllText($p,'{"Status":"Error","Stage":"ProcessCheck","Error":"Application process running: HTKK","InstalledVersion":"1.0.0","LatestVersion":"2.0.0"}'); $s = Get-LauncherStatus (Join-Path $root 'missing') $p; foreach ($value in @('Running','last task result: 1','may be stale','ProcessCheck','Application process running: HTKK','1.0.0','2.0.0')) { if (-not $s.Contains($value)) { throw "Missing: $value" } }; [IO.File]::WriteAllText($p,'{'); if ((Get-LauncherStatus (Join-Path $root 'missing') $p) -notmatch 'invalid') { throw 'Malformed result not reported' } }
    Test-Case 'launcher reads auto-update metadata and extended result' { $text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'HttkLauncher.ps1')); . ([scriptblock]::Create($text.Substring($text.IndexOf('function Get-InstalledRelease'), $text.IndexOf('if ($CheckOnly)') - $text.IndexOf('function Get-InstalledRelease')))); $app = Join-Path $root 'appinstall'; $project = Join-Path $app 'Project'; [IO.Directory]::CreateDirectory($project) | Out-Null; $cp = Join-Path $project 'HTKK.exe.config'; [IO.File]::WriteAllText($cp,'<configuration><appSettings><add key="VERSION" value="5.8.6"/></appSettings></configuration>'); $autoDir = Join-Path $app 'AutoUpdate'; [IO.Directory]::CreateDirectory($autoDir) | Out-Null; $ap = Join-Path $autoDir 'AppSchedulerCf.xml'; [IO.File]::WriteAllText($ap,'<AppSchedule><Task><AppVersion>5.8.4</AppVersion></Task></AppSchedule>'); $rp = Join-Path $root 'blocked-result.json'; [IO.File]::WriteAllText($rp,'{"Status":"Blocked","InstalledVersion":"5.8.6","LatestVersion":"5.8.6","UserVisibleVersion":"5.8.4","VersionMismatch":true,"BlockedProcesses":["HTKK","Client_VersionUpdate"]}'); $s = Get-LauncherStatus $cp $rp; foreach ($value in @('User-visible HTTK version (live): 5.8.4','Version mismatch: HTKK reports 5.8.4 but the release indicator is 5.8.6','UserVisibleVersion: 5.8.4','BlockedProcesses: HTKK, Client_VersionUpdate','VersionMismatch: True')) { if (-not $s.Contains($value)) { throw "Missing: $value" } }; [IO.File]::WriteAllText($ap,'<!DOCTYPE x [<!ENTITY x SYSTEM "file:///nonexistent">]><AppSchedule/>'); Expect-Throw { Get-AutoUpdateRelease $ap } }
    Test-Case 'XML release indicator' { $p = Join-Path $root 'version.config'; [IO.File]::WriteAllText($p,'<configuration><appSettings><add key="VERSION" value="5.8.4"/></appSettings></configuration>'); $c=$config.Clone(); $c.ReleaseIndicatorPath=$p; if ((Get-HttkInstalledVersion $c).ToString() -ne '5.8.4') { throw 'Wrong version' }; [IO.File]::WriteAllText($p,'<!DOCTYPE x [<!ENTITY x SYSTEM "file:///nonexistent">]><configuration/>'); Expect-Throw { Get-HttkInstalledVersion $c } }
    Test-Case 'auto-update version state parsing' { $c = Copy-UniqueConfig $config; $dir = Join-Path $c.InstallDirectory 'AutoUpdate'; [IO.Directory]::CreateDirectory($dir) | Out-Null; $p = Join-Path $dir 'AppSchedulerCf.xml'; [IO.File]::WriteAllText($p,'<AppSchedule><Task><AppVersion>5.8.4</AppVersion></Task></AppSchedule>'); $s = Get-HttkAutoUpdateVersionState $c; if (-not $s.Exists -or $s.Version.ToString() -ne '5.8.4') { throw 'Wrong auto-update version' }; [IO.File]::WriteAllText($p,'<AppSchedule><Task><AppVersion></AppVersion></Task></AppSchedule>'); $s = Get-HttkAutoUpdateVersionState $c; if (-not $s.Exists -or $null -ne $s.Version) { throw 'Empty auto-update version not represented' }; [IO.File]::WriteAllText($p,'<AppSchedule><Task><AppVersion>bad</AppVersion></Task></AppSchedule>'); Expect-Throw { Get-HttkAutoUpdateVersionState $c }; [IO.File]::WriteAllText($p,'<!DOCTYPE x [<!ENTITY x SYSTEM "file:///nonexistent">]><AppSchedule/>'); Expect-Throw { Get-HttkAutoUpdateVersionState $c } }
    Test-Case 'auto-update version synchronization' { $c = Copy-UniqueConfig $config; $dir = Join-Path $c.InstallDirectory 'AutoUpdate'; [IO.Directory]::CreateDirectory($dir) | Out-Null; $p = Join-Path $dir 'AppSchedulerCf.xml'; $xml = "<?xml version=`"1.0`" encoding=`"utf-8`"?><AppSchedule><Task><Proxy>secret</Proxy><AppVersion>5.8.4</AppVersion></Task></AppSchedule>"; [IO.File]::WriteAllText($p,$xml); $s = Sync-HttkAutoUpdateVersion -Config $c -ExpectedVersion ([version]'5.8.6'); if ($s.Version.ToString() -ne '5.8.6') { throw 'Version not synchronized' }; $text = [IO.File]::ReadAllText($p); if (-not $text.Contains('<Proxy>secret</Proxy>') -or -not $text.Contains('<AppVersion>5.8.6</AppVersion>')) { throw 'XML not preserved' }; $bytes = [IO.File]::ReadAllBytes($p); if ($bytes[0] -eq 0xEF) { throw 'UTF-8 BOM added' }; [IO.File]::WriteAllText($p,$xml,(New-Object Text.UTF8Encoding($true))); $s = Sync-HttkAutoUpdateVersion -Config $c -ExpectedVersion ([version]'5.8.6'); $bytes = [IO.File]::ReadAllBytes($p); if (-not ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) { throw 'UTF-8 BOM lost' } }
    Test-Case 'auto-update synchronization rollback preserves original' {
        & (Get-Module HttkUpdater) {
            function script:Get-HttkAutoUpdateVersionState {
                param([hashtable]$Config)
                $global:HttkSyncStateCalls += 1
                $path = Join-Path $Config.InstallDirectory 'AutoUpdate\AppSchedulerCf.xml'
                if ($global:HttkSyncStateCalls -eq 1) { return [pscustomobject]@{ Path=$path; Exists=$true; Version=[version]'1.0.0'; RawValue='1.0.0' } }
                return [pscustomobject]@{ Path=$path; Exists=$true; Version=[version]'9.9.9'; RawValue='9.9.9' }
            }
        }
        try {
            $c = Copy-UniqueConfig $config
            $dir = Join-Path $c.InstallDirectory 'AutoUpdate'
            [IO.Directory]::CreateDirectory($dir) | Out-Null
            $p = Join-Path $dir 'AppSchedulerCf.xml'
            $xml = '<AppSchedule><Task><Proxy>secret</Proxy><AppVersion>1.0.0</AppVersion></Task></AppSchedule>'
            [IO.File]::WriteAllText($p,$xml)
            $originalBase64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($p))
            $global:HttkSyncStateCalls = 0
            Expect-Throw { Sync-HttkAutoUpdateVersion -Config $c -ExpectedVersion ([version]'2.0.0') }
            if ([Convert]::ToBase64String([IO.File]::ReadAllBytes($p)) -ne $originalBase64) { throw 'Original XML not restored' }
        } finally {
            Import-Module (Join-Path $PSScriptRoot 'HttkUpdater.psm1') -Force
            Remove-Variable HttkSyncStateCalls -Scope Global -ErrorAction SilentlyContinue
        }
    }
    Test-Case 'valid configuration' { Assert-HttkConfig $config }
    Test-Case 'overlapping directories rejected' { $c = $config.Clone(); $c.WorkDirectory = Join-Path $c.InstallDirectory 'work'; Expect-Throw { Assert-HttkConfig $c } }
    Test-Case 'external data rejected' { $c = $config.Clone(); $c.DataPaths = @($root); Expect-Throw { Assert-HttkConfig $c } }
    Test-Case 'unverified indicator rejected' { $c = $config.Clone(); $c.ReleaseIndicatorVerified = 'true'; Expect-Throw { Assert-HttkConfig $c } }
    Test-Case 'invalid digest rejected' { $c = $config.Clone(); $c.SevenZipSha256 = 'bad'; Expect-Throw { Assert-HttkConfig $c } }
    Test-Case 'existing download survives failure' { $p = Join-Path $root 'existing'; [IO.File]::WriteAllText($p,'preserve'); Expect-Throw { Save-HttkDownload -Uri 'http://localhost/' -Path $p -MaxBytes 10 }; if ([IO.File]::ReadAllText($p) -cne 'preserve') { throw 'Existing file changed' } }
    Test-Case 'missing trusted extractor rejected' { Expect-Throw { Expand-HttkArchive -Config $config -Archive (Join-Path $root 'archive') -Destination (Join-Path $root 'extract') } }
    Test-Case 'missing data blocks backup' { [IO.Directory]::CreateDirectory($config.InstallDirectory) | Out-Null; Expect-Throw { Backup-HttkInstallation $config }; if (Test-Path -LiteralPath $config.BackupDirectory) { throw 'Backup created despite missing data' } }
    Test-Case 'backup and restore verification' { [IO.Directory]::CreateDirectory($config.DataPaths[0]) | Out-Null; [IO.File]::WriteAllText((Join-Path $config.DataPaths[0] 'sample.txt'),'synthetic'); $b = Backup-HttkInstallation $config; Compare-HttkManifest -Expected @(Get-HttkManifest $config.InstallDirectory) -Actual @(Get-HttkManifest $b.RestoreVerification); if (-not (Test-Path -LiteralPath $b.Manifest)) { throw 'Manifest missing' } }
    Test-Case 'manifest detects modification' { [IO.File]::WriteAllText((Join-Path $config.RestoreVerificationDirectory 'data\sample.txt'),'changed'); Expect-Throw { Compare-HttkManifest -Expected @(Get-HttkManifest $config.InstallDirectory) -Actual @(Get-HttkManifest $config.RestoreVerificationDirectory) } }
    Test-Case 'existing backup not overwritten' { Expect-Throw { Backup-HttkInstallation $config } }
    Test-Case 'invalid indicator rejected' { [IO.File]::WriteAllText($config.ReleaseIndicatorPath,'1.2'); Expect-Throw { Get-HttkInstalledVersion $config } }
    Test-Case 'running process blocks update' { $c = $config.Clone(); $c.ProcessNames = @((Get-Process -Id $PID).ProcessName); Expect-Throw { Assert-HttkNotRunning $c } }
    Test-Case 'missing installers rejected' { Expect-Throw { Assert-HttkSignatures -Config $config -Directory $config.InstallDirectory } }
    Test-Case 'configuration error reported safely' { $c = Copy-UniqueConfig $config; $c.SevenZipSha256 = 'bad'; $r = Invoke-HttkUpdate $c; if ($r.Status -ne 'Error' -or $r.Stage -ne 'Configuration' -or $r.InstallerValidated) { throw 'Unexpected result' }; if ($r.PSObject.Properties['Backup'] -or $r.PSObject.Properties['Work']) { throw 'Missing directories reported as present' }; $c.WorkDirectory = $null; $c.BackupDirectory = $null; $r = Invoke-HttkUpdate $c; if ($r.Status -ne 'Error' -or $r.PSObject.Properties['Backup'] -or $r.PSObject.Properties['Work']) { throw 'Null directories reported' } }
    Test-Case 'process blocked result includes discovered status' { & (Get-Module HttkUpdater) { function script:Get-HttkInstalledVersion { [version]'1.0.0' }; function script:Get-HttkRelease { [pscustomobject]@{ Version=[version]'2.0.0'; Uri='https://example.invalid/' } } }; try { $c = Copy-UniqueConfig $config; $processName = (Get-Process -Id $PID).ProcessName; $c.ProcessNames = @($processName); $r = Invoke-HttkUpdate $c; if ($r.Status -ne 'Blocked' -or $r.Stage -ne 'ProcessCheck' -or $r.InstallerValidated) { throw 'Unexpected result' }; if ($r.PSObject.Properties['Error'] -and $r.Error) { throw 'Blocked run reported as an error' }; if ($r.InstalledVersion -ne '1.0.0' -or $r.LatestVersion -ne '2.0.0') { throw 'Versions missing from blocked result' }; if (-not (@($r.BlockedProcesses) -contains $processName)) { throw 'Blocking process missing' }; if ($r.PSObject.Properties['Backup'] -or $r.PSObject.Properties['Work']) { throw 'Missing directories reported as present' } } finally { Import-Module (Join-Path $PSScriptRoot 'HttkUpdater.psm1') -Force } }
    Test-Case 'running process does not block current install' { & (Get-Module HttkUpdater) { function script:Get-HttkInstalledVersion { [version]'2.0.0' }; function script:Get-HttkRelease { [pscustomobject]@{ Version=[version]'2.0.0'; Uri='https://example.invalid/' } } }; try { $c = Copy-UniqueConfig $config; $c.ProcessNames = @((Get-Process -Id $PID).ProcessName); $r = Invoke-HttkUpdate $c; if ($r.Status -ne 'Current' -or $r.InstalledVersion -ne '2.0.0') { throw 'Current install was blocked' } } finally { Import-Module (Join-Path $PSScriptRoot 'HttkUpdater.psm1') -Force } }
    Test-Case 'current install repairs stale auto-update version' { & (Get-Module HttkUpdater) { function script:Get-HttkInstalledVersion { [version]'2.0.0' }; function script:Get-HttkRelease { [pscustomobject]@{ Version=[version]'2.0.0'; Uri='https://example.invalid/' } }; function script:Assert-HttkElevation {} }; try { $c = Copy-UniqueConfig $config; $dir = Join-Path $c.InstallDirectory 'AutoUpdate'; [IO.Directory]::CreateDirectory($dir) | Out-Null; [IO.File]::WriteAllText((Join-Path $dir 'AppSchedulerCf.xml'),'<AppSchedule><Task><AppVersion>1.0.0</AppVersion></Task></AppSchedule>'); $r = Invoke-HttkUpdate $c; if ($r.Status -ne 'Repaired' -or $r.UserVisibleVersion -ne '2.0.0' -or $r.VersionMismatch) { throw 'Repair result unexpected' }; $s = Get-HttkAutoUpdateVersionState $c; if ($s.Version.ToString() -ne '2.0.0') { throw 'Auto-update version not repaired' } } finally { Import-Module (Join-Path $PSScriptRoot 'HttkUpdater.psm1') -Force } }
    Test-Case 'successful update synchronizes auto-update version' {
        & (Get-Module HttkUpdater) {
            function script:Get-HttkInstalledVersion { if ($global:HttkMockInstalledAfter) { [version]'2.0.0' } else { [version]'1.0.0' } }
            function script:Get-HttkRelease { [pscustomobject]@{ Version=[version]'2.0.0'; Uri='https://example.invalid/' } }
            function script:Assert-HttkElevation {}
            function script:Save-HttkDownload {}
            function script:Expand-HttkArchive {}
            function script:Assert-HttkSignatures { 'C:\mock\HTKK.msi' }
            function script:Assert-HttkNotRunning {}
            function script:Backup-HttkInstallation { [pscustomobject]@{ Backup='backup'; RestoreVerification='verified'; Manifest='manifest' } }
            function script:Get-ItemProperty { [CmdletBinding()] param([string[]]$Path) [pscustomobject]@{ DisplayName='HTKK'; InstallLocation=$global:HttkMockInstallDir; PSChildName='{00000000-0000-0000-0000-000000000000}' } }
            function script:Start-Process { [CmdletBinding()] param([string]$FilePath,[object[]]$ArgumentList,[switch]$Wait,[switch]$PassThru) $global:HttkMockStartCount += 1; if ($global:HttkMockStartCount -ge 2) { $global:HttkMockInstalledAfter = $true }; [pscustomobject]@{ ExitCode=0 } }
        }
        try {
            $c = Copy-UniqueConfig $config
            $global:HttkMockInstallDir = $c.InstallDirectory
            $global:HttkMockInstalledAfter = $false
            $global:HttkMockStartCount = 0
            $dir = Join-Path $c.InstallDirectory 'AutoUpdate'
            [IO.Directory]::CreateDirectory($dir) | Out-Null
            [IO.File]::WriteAllText((Join-Path $dir 'AppSchedulerCf.xml'),'<AppSchedule><Task><AppVersion>1.0.0</AppVersion></Task></AppSchedule>')
            $r = Invoke-HttkUpdate $c
            if ($r.Status -ne 'Updated' -or -not $r.InstallerValidated -or $r.VersionMismatch -or $r.UserVisibleVersion -ne '2.0.0') { throw 'Unexpected update result' }
            $s = Get-HttkAutoUpdateVersionState $c
            if ($s.Version.ToString() -ne '2.0.0') { throw 'Auto-update version not synchronized after update' }
        } finally {
            Import-Module (Join-Path $PSScriptRoot 'HttkUpdater.psm1') -Force
            Remove-Variable HttkMockInstallDir,HttkMockInstalledAfter,HttkMockStartCount -Scope Global -ErrorAction SilentlyContinue
        }
    }
    Test-Case 'download failure prevents uninstall' { & (Get-Module HttkUpdater) { function script:Get-HttkInstalledVersion { [version]'1.0.0' }; function script:Get-HttkRelease { [pscustomobject]@{ Version=[version]'2.0.0'; Uri='https://example.invalid/' } }; function script:Assert-HttkElevation {} ; function script:Save-HttkDownload { throw 'Simulated download failure' } }; try { $r = Invoke-HttkUpdate $config; if ($r.Status -ne 'Error' -or $r.Stage -ne 'Download' -or $r.InstallerValidated) { throw 'Download failure not reported' } } finally { Import-Module (Join-Path $PSScriptRoot 'HttkUpdater.psm1') -Force } }
} finally {
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
"Passed: $script:passed; Failed: $script:failed"
if ($script:failed) { exit 1 }
