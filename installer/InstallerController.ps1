param(
    [Parameter(Mandatory)]
    [ValidateSet('Install','Switch','Repair','Uninstall','Recover')]
    [string]$Action,

    [ValidateSet('Online','Offline')]
    [string]$Mode = 'Offline',

    [Parameter(Mandatory)]
    [string]$PackageRoot,

    [Parameter(Mandatory)]
    [string]$GameRoot
)

$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 compatible SHA hashing.
if (-not (Get-Command Get-FileHash -ErrorAction SilentlyContinue)) {
    function Get-FileHash {
        [CmdletBinding(DefaultParameterSetName='Path')]
        param(
            [Parameter(Mandatory,Position=0,ParameterSetName='Path')]
            [string[]]$Path,

            [Parameter(Mandatory,ParameterSetName='LiteralPath')]
            [string[]]$LiteralPath,

            [string]$Algorithm = 'SHA256'
        )

        $Targets = if ($PSCmdlet.ParameterSetName -eq 'LiteralPath') {
            $LiteralPath
        } else {
            $Path
        }

        foreach ($Target in $Targets) {
            $Resolved = $ExecutionContext.SessionState.Path.
                GetUnresolvedProviderPathFromPSPath($Target)

            $Hasher = [System.Security.Cryptography.HashAlgorithm]::Create($Algorithm)

            if ($null -eq $Hasher) {
                throw "Unsupported hash algorithm: $Algorithm"
            }

            $Stream = [System.IO.File]::OpenRead($Resolved)

            try {
                $Bytes = $Hasher.ComputeHash($Stream)
                $Hex = -join ($Bytes | ForEach-Object {
                    $_.ToString('X2')
                })
            }
            finally {
                $Stream.Dispose()
                $Hasher.Dispose()
            }

            [pscustomobject]@{
                Algorithm = $Algorithm
                Hash = $Hex
                Path = $Resolved
            }
        }
    }
}
$DiagnosticRoot = Join-Path $env:LOCALAPPDATA `
    'LotGH-English-Translation\Logs'

New-Item -ItemType Directory `
    -Path $DiagnosticRoot -Force | Out-Null

$DiagnosticLog = Join-Path $DiagnosticRoot (
    'controller-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '.log'
)

Start-Transcript -Path $DiagnosticLog -Force

trap {
    Write-Host 'UNHANDLED CONTROLLER EXCEPTION'
    Write-Host $_.Exception.ToString()
    Write-Host $_.ScriptStackTrace

    try {
        Stop-Transcript | Out-Null
    }
    catch {}

    exit 1
}

$GameRoot = [IO.Path]::GetFullPath($GameRoot).TrimEnd('\')
$PackageRoot = [IO.Path]::GetFullPath($PackageRoot).TrimEnd('\')

$AllowedPackage = [IO.Path]::GetFullPath(
    (Join-Path $PSScriptRoot '..')
).TrimEnd('\')

if ($PackageRoot -ne $AllowedPackage) {
    throw 'Installer package root does not match the extracted package.'
}

if ($Mode -notin @('Online','Offline')) {
    throw 'Unsupported installation profile.'
}

$JapaneseHash = 'FCC4FC39C862F84586E4E185EE485A69B0487B7C9578D0CEFDD548EDE7B3891D'
$EnglishHash = 'F8137EA2FDA08B9DCAFC47679D4E12C223032744115DBF7D7DD728F240371C6D'

$RuntimeHashes = [ordered]@{
    'xlive.dll' = '2239E7C6D22ACE00ED44F48518CEBCD31DEAC2C6E07629DECF98A3899690EA25'
    'xlive.ini' = 'CCA83121E9425941359E3633D582D6FDAAA9945049BC4731E1A2257208334834'
}

function Assert-Safe([string]$Path) {
    $Current = [IO.Path]::GetFullPath($Path)

    while ($Current) {
        if (Test-Path -LiteralPath $Current) {
            $Item = Get-Item -LiteralPath $Current -Force

            if ($Item.Attributes -band
                [IO.FileAttributes]::ReparsePoint) {
                throw "Unsafe redirected path: $Current"
            }
        }

        $Parent = Split-Path $Current -Parent

        if (!$Parent -or $Parent -eq $Current) {
            break
        }

        $Current = $Parent
    }
}

function Assert-Hash([string]$Path,[string]$Expected) {
    Assert-Safe $Path

    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing file: $Path"
    }

    if ((Get-FileHash -LiteralPath $Path).Hash -ne $Expected) {
        throw "Hash mismatch: $Path"
    }
}

function Assert-GameClosed {
    if (Get-Process -Name 'ginei','GinLauncher' `
        -ErrorAction SilentlyContinue) {
        throw 'Close the game and launcher before continuing.'
    }
}

Assert-Safe $GameRoot
Assert-Safe $PackageRoot
Assert-GameClosed

if (!(Test-Path -LiteralPath $GameRoot -PathType Container)) {
    throw 'Selected game directory does not exist.'
}

$GameExecutable = Join-Path $GameRoot 'ginei.exe'
if (!(Test-Path -LiteralPath $GameExecutable -PathType Leaf)) {
    throw 'Selected directory does not contain ginei.exe.'
}

$Installer = Join-Path $PackageRoot 'installer'

$ArchiveEngine = Join-Path $Installer 'TransactionEngine.ps1'
$ExecutableEngine = Join-Path $Installer 'ExecutableEngine.ps1'
$RuntimeEngine = Join-Path $Installer 'RuntimeEngine.ps1'
$CompatibilityEngine = Join-Path $Installer 'CompatibilityEngine.ps1'
$StateEngine = Join-Path $Installer 'StateEngine.ps1'
$Coordinator = Join-Path $Installer 'ControllerTransaction.ps1'

foreach ($Path in @(
    $ArchiveEngine,
    $ExecutableEngine,
    $RuntimeEngine,
    $CompatibilityEngine,
    $StateEngine,
    $Coordinator
)) {
    Assert-Safe $Path

    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing installer component: $Path"
    }
}

$StateRoot = Join-Path $GameRoot '.LotGH-English-Translation'
$ArchiveState = Join-Path $StateRoot 'current-install.json'
$RuntimeState = Join-Path $StateRoot 'runtime\runtime-state.json'
$ControllerLock = Join-Path $StateRoot 'controller.lock'

foreach ($Path in @(
    $StateRoot,
    $ArchiveState,
    $RuntimeState,
    $ControllerLock
)) {
    Assert-Safe $Path
}

New-Item -ItemType Directory -Path $StateRoot -Force |
    Out-Null

$Lock = [IO.File]::Open(
    $ControllerLock,
    [IO.FileMode]::OpenOrCreate,
    [IO.FileAccess]::ReadWrite,
    [IO.FileShare]::None
)

function Invoke-Component {
    param([string]$Engine,[string]$Operation)

    Assert-GameClosed

    & $Engine `
        -Action $Operation `
        -PackageRoot $PackageRoot `
        -GameRoot $GameRoot
}

function Get-Compatibility {
    & $CompatibilityEngine `
        -PackageRoot $PackageRoot `
        -GameRoot $GameRoot
}

function Get-ManagedState {
    & $StateEngine `
        -PackageRoot $PackageRoot `
        -GameRoot $GameRoot
}

function Get-ControllerTransaction {
    & $Coordinator `
        -Action Inspect `
        -PackageRoot $PackageRoot `
        -GameRoot $GameRoot
}

function Assert-OnlineFinal {
    $Compatibility = Get-Compatibility
    $Managed = Get-ManagedState

    if ($Compatibility.EnglishFiles -ne 47 -or
        $Compatibility.MissingFiles -ne 0 -or
        $Compatibility.UnknownFiles -ne 0) {
        throw 'Final English archive verification failed.'
    }

    if (!$Managed.MaintenanceAllowed -or
        !$Managed.BackupVerified -or
        $Managed.Status -ne 'Installed') {
        throw 'Final archive transaction state invalid.'
    }

    Assert-Hash `
        (Join-Path $GameRoot 'ginei.exe') `
        $JapaneseHash

    foreach ($Name in @('xlive.dll','xlive.ini')) {
        if (Test-Path -LiteralPath (Join-Path $GameRoot $Name)) {
            throw "Unexpected local runtime override: $Name"
        }
    }

    Assert-Safe $RuntimeState

    $Profile = Get-Content `
        -LiteralPath $RuntimeState -Raw |
        ConvertFrom-Json

    if ($Profile.Status -ne 'Online') {
        throw 'Final runtime state is not Online.'
    }

    $Records = @(Get-RuntimeRestoreRecords)

    if ($Records.Count -ne 2) {
        throw 'Online runtime recovery records are incomplete.'
    }

    Write-Host 'FINAL ENGLISH ARCHIVES: 47/47 PASS'
    Write-Host 'FINAL JAPANESE EXECUTABLE: PASS'
    Write-Host 'FINAL ONLINE RUNTIME: PASS'
    Write-Host 'FINAL MANAGED STATE: PASS'
}
function Assert-OfflineFinal {
    $Compatibility = Get-Compatibility
    $Managed = Get-ManagedState

    if ($Compatibility.EnglishFiles -ne 47 -or
        $Compatibility.MissingFiles -ne 0 -or
        $Compatibility.UnknownFiles -ne 0) {
        throw 'Final English archive verification failed.'
    }

    if (!$Managed.MaintenanceAllowed -or
        !$Managed.BackupVerified -or
        $Managed.Status -ne 'Installed') {
        throw 'Final archive transaction state invalid.'
    }

    Assert-Hash `
        (Join-Path $GameRoot 'ginei.exe') `
        $EnglishHash

    foreach ($Name in $RuntimeHashes.Keys) {
        Assert-Hash `
            (Join-Path $GameRoot $Name) `
            $RuntimeHashes[$Name]
    }

    Assert-Safe $RuntimeState

    $Profile = Get-Content `
        -LiteralPath $RuntimeState -Raw |
        ConvertFrom-Json

    if ($Profile.Status -ne 'Offline') {
        throw 'Final runtime state is not Offline.'
    }

    Write-Host 'FINAL ENGLISH ARCHIVES: 47/47 PASS'
    Write-Host 'FINAL ENGLISH EXECUTABLE: PASS'
    Write-Host 'FINAL OFFLINE RUNTIME: PASS'
    Write-Host 'FINAL MANAGED STATE: PASS'
}

function Get-RuntimeRestoreRecords {
    if (!(Test-Path -LiteralPath $RuntimeState -PathType Leaf)) {
        return
    }

    $Profile = Get-Content `
        -LiteralPath $RuntimeState -Raw |
        ConvertFrom-Json

    if ($Profile.Schema -ne 1 -or
        $Profile.BackupId -notmatch '^[a-f0-9]{32}$') {
        throw 'Invalid runtime restoration record.'
    }

    $Records = @($Profile.Files)

    if ($Records.Count -ne 2 -or
        @($Records.Name | Select-Object -Unique).Count -ne 2) {
        throw 'Invalid runtime restoration file count.'
    }

    foreach ($Record in $Records) {
        if ($Record.Name -notin @('xlive.dll','xlive.ini') -or
            $Record.Existed -isnot [bool]) {
            throw 'Invalid runtime restoration file record.'
        }

        if ($Record.Existed) {
            if ($Record.OriginalSHA256 -notmatch '^[A-Fa-f0-9]{64}$') {
                throw 'Invalid original runtime hash.'
            }

            $Backup = Join-Path `
                "$StateRoot\runtime\$($Profile.BackupId)" `
                $Record.Name

            Assert-Hash $Backup $Record.OriginalSHA256
        }

        $Record
    }
}

function Assert-RestoredFinal {
    param($RuntimeRecords)

    $Compatibility = Get-Compatibility

    if ($Compatibility.JapaneseFiles -ne 47 -or
        $Compatibility.MissingFiles -ne 0 -or
        $Compatibility.UnknownFiles -ne 0) {
        throw 'Final Japanese archive verification failed.'
    }

    Assert-Hash `
        (Join-Path $GameRoot 'ginei.exe') `
        $JapaneseHash

    foreach ($Record in $RuntimeRecords) {
        $Target = Join-Path $GameRoot $Record.Name

        Assert-Safe $Target

        if ($Record.Existed) {
            Assert-Hash $Target $Record.OriginalSHA256
        }
        elseif (Test-Path -LiteralPath $Target) {
            throw "Added runtime file remains: $($Record.Name)"
        }
    }

    if ((Test-Path -LiteralPath $ArchiveState) -or
        (Test-Path -LiteralPath $RuntimeState)) {
        throw 'Active installation records remain.'
    }

    Write-Host 'FINAL JAPANESE ARCHIVES: 47/47 PASS'
    Write-Host 'FINAL JAPANESE EXECUTABLE: PASS'
    Write-Host 'FINAL RUNTIME RESTORATION: PASS'
}

try {
    Assert-GameClosed

    # Handle unfinished coordinated transactions before
    # ordinary installation compatibility checks.

    $Pending = Get-ControllerTransaction

    if ($Pending.Active) {
        if ($Action -ne 'Recover') {
            throw 'An unfinished controller transaction requires recovery.'
        }

        if ($Pending.Status -eq 'Committed') {
            throw 'Interrupted commit finalization requires inspection.'
        }

        Invoke-Component $Coordinator 'Rollback'

        if ((Get-ControllerTransaction).Active) {
            throw 'Controller recovery remains incomplete.'
        }

        Write-Host 'CONTROLLER SNAPSHOT RECOVERY SUCCESSFUL'
        return
    }

    $Managed = Get-ManagedState
    $Compatibility = Get-Compatibility

    if ($Managed.Classification -eq 'LegacyInstallation') {
        throw 'Legacy installation detected. Maintenance blocked.'
    }

    $RuntimeRecords = @()

    switch ($Action) {
        'Install' {
            if ($Managed.Classification -ne 'NoActiveInstallation' -or
                $Compatibility.Classification -ne 'CleanJapanese') {
                throw 'A clean Japanese 1.0.1 installation is required.'
            }

            if (Test-Path -LiteralPath $RuntimeState) {
                throw 'Existing runtime recovery record detected.'
            }
        }

        'Repair' {
            if (!$Managed.MaintenanceAllowed -or
                $Managed.Status -ne 'Installed') {
                throw 'A verified managed installation is required.'
            }

            if (!(Test-Path -LiteralPath $RuntimeState -PathType Leaf)) {
                throw 'Missing runtime configuration record.'
            }

            $RuntimeRecords = @(Get-RuntimeRestoreRecords)

            $Profile = Get-Content `
                -LiteralPath $RuntimeState -Raw |
                ConvertFrom-Json

            if ($Profile.Status -ne $Mode) {
                throw 'Installed profile does not match the selected profile. Use configuration switching.'
            }
        }

        'Switch' {
            if (!$Managed.MaintenanceAllowed -or
                $Managed.RecoveryRequired -or
                $Compatibility.EnglishFiles -ne 47) {
                throw 'A healthy managed installation is required.'
            }

            if (!(Test-Path -LiteralPath $RuntimeState -PathType Leaf)) {
                throw 'Missing runtime configuration record.'
            }

            $RuntimeRecords = @(Get-RuntimeRestoreRecords)
        }

        default {
            if (!$Managed.MaintenanceAllowed) {
                throw 'No verified managed installation found.'
            }

            $RuntimeRecords = @(Get-RuntimeRestoreRecords)
        }
    }

    Invoke-Component $Coordinator 'Begin'

    try {
        switch ($Action) {
            'Install' {
                Invoke-Component $RuntimeEngine $Mode
                Invoke-Component $ExecutableEngine $Mode
                Invoke-Component $ArchiveEngine 'Install'

                if ($Mode -eq 'Online') {
                    Assert-OnlineFinal
                }
                else {
                    Assert-OfflineFinal
                }
            }

            'Repair' {
                Invoke-Component $RuntimeEngine $Mode
                Invoke-Component $ExecutableEngine $Mode
                Invoke-Component $ArchiveEngine 'Repair'

                if ($Mode -eq 'Online') {
                    Assert-OnlineFinal
                }
                else {
                    Assert-OfflineFinal
                }
            }

            'Switch' {
                Invoke-Component $RuntimeEngine $Mode
                Invoke-Component $ExecutableEngine $Mode

                if ($Mode -eq 'Online') {
                    Assert-OnlineFinal
                }
                else {
                    Assert-OfflineFinal
                }
            }

            default {
                Invoke-Component $ArchiveEngine 'Restore'

                if (Test-Path -LiteralPath $RuntimeState) {
                    Invoke-Component $RuntimeEngine 'Restore'
                }

                Invoke-Component $ExecutableEngine 'Restore'

                Assert-RestoredFinal $RuntimeRecords
            }
        }

        Assert-GameClosed

        Invoke-Component $Coordinator 'Commit'

        if ((Get-ControllerTransaction).Active) {
            throw 'Controller transaction remains active.'
        }
    }
    catch {
        $Failure = $_

        Write-Host "CONTROLLER OPERATION FAILED: $($Failure.Exception.Message)"

        $Pending = Get-ControllerTransaction

        if ($Pending.Active -and
            $Pending.Status -ne 'Committed') {
            try {
                Invoke-Component $Coordinator 'Rollback'

                if ((Get-ControllerTransaction).Active) {
                    throw 'Active transaction remains after rollback.'
                }

                Write-Host 'COORDINATED CONTROLLER ROLLBACK SUCCESSFUL'
            }
            catch {
                Write-Host "ROLLBACK ERROR: $($_.Exception.Message)"

                throw 'Controller operation and rollback failed. Recovery required.'
            }
        }
        else {
            Write-Host 'Automatic rollback unavailable; inspect transaction state.'
        }

        throw $Failure
    }

    Write-Host "UNIFIED ONLINE/OFFLINE CONTROLLER SUCCESSFUL: $Action"
}
finally {
    $Lock.Dispose()
}

Stop-Transcript | Out-Null

