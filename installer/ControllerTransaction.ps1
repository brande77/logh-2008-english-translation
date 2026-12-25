param(
    [Parameter(Mandatory)]
    [ValidateSet('Begin','Commit','Rollback','Inspect','Recover')]
    [string]$Action,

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

$GameRoot = [IO.Path]::GetFullPath($GameRoot).TrimEnd('\')
$PackageRoot = [IO.Path]::GetFullPath($PackageRoot).TrimEnd('\')

# Public installer transaction scope is constrained by validated relative targets and Assert-Safe.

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

function Safe-Path([string]$Base,[string]$Relative) {
    if ([IO.Path]::IsPathRooted($Relative) -or
        $Relative -match '(^|[\\/])\.\.([\\/]|$)' -or
        $Relative -match ':') {
        throw "Unsafe relative path: $Relative"
    }

    $Base = [IO.Path]::GetFullPath($Base).TrimEnd('\')
    $Path = [IO.Path]::GetFullPath(
        (Join-Path $Base $Relative)
    )

    if (!$Path.StartsWith(
        "$Base\",
        [StringComparison]::OrdinalIgnoreCase
    )) {
        throw 'Path escapes its permitted directory.'
    }

    Assert-Safe $Path

    return $Path
}

function Get-Hash([string]$Path) {
    Assert-Safe $Path

    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing file: $Path"
    }

    return (Get-FileHash -LiteralPath $Path).Hash
}

function Assert-Hash([string]$Path,[string]$Expected) {
    if ((Get-Hash $Path) -ne $Expected) {
        throw "Hash mismatch: $Path"
    }
}

function Copy-Verified(
    [string]$From,
    [string]$To,
    [string]$Expected
) {
    Assert-Hash $From $Expected
    Assert-Safe $To

    New-Item -ItemType Directory `
        -Path (Split-Path $To -Parent) `
        -Force | Out-Null

    Copy-Item -LiteralPath $From `
        -Destination $To -Force

    Assert-Hash $To $Expected
}

function Write-Journal($Record,[string]$Path) {
    Assert-Safe $Path

    $Temp = "$Path.new-$([guid]::NewGuid().ToString('N'))"

    $Json = $Record | ConvertTo-Json -Depth 16

    $Bytes = [Text.UTF8Encoding]::new($false).GetBytes($Json)

    $Stream = [IO.File]::Open(
        $Temp,
        [IO.FileMode]::CreateNew,
        [IO.FileAccess]::Write,
        [IO.FileShare]::None
    )

    try {
        $Stream.Write($Bytes,0,$Bytes.Length)
        $Stream.Flush($true)
    }
    finally {
        $Stream.Dispose()
    }

    if (Test-Path -LiteralPath $Path) {
        [IO.File]::Replace(
            $Temp,
            $Path,
            "$Path.previous-$([guid]::NewGuid().ToString('N'))"
        )
    }
    else {
        [IO.File]::Move($Temp,$Path)
    }
}

Assert-Safe $GameRoot
Assert-Safe $PackageRoot

if (!(Test-Path -LiteralPath $GameRoot -PathType Container)) {
    throw 'Isolated game directory missing.'
}

if (Get-Process -Name 'ginei','GinLauncher' `
    -ErrorAction SilentlyContinue) {
    throw 'Close the game and launcher before continuing.'
}

$Manifest = @(
    Import-Csv -LiteralPath (
        Safe-Path $PackageRoot 'manifests\binary-patches.csv'
    )
)

if ($Manifest.Count -ne 47) {
    throw 'Invalid shared archive manifest.'
}

$Targets = @(
    foreach ($Row in $Manifest) {
        if ($Row.RelativePath -notmatch
            '^data\\[A-Za-z0-9_-]+(?:\\[A-Za-z0-9_-]+)*\.(arc|mvx)$') {
            throw "Unsafe archive target: $($Row.RelativePath)"
        }

        $Row.RelativePath
    }

    'ginei.exe'
    'xlive.dll'
    'xlive.ini'
)

if (@($Targets | Select-Object -Unique).Count -ne 50) {
    throw 'Invalid or duplicate game file targets.'
}

$Targets += @(
    '.LotGH-English-Translation\current-install.json',
    '.LotGH-English-Translation\runtime\runtime-state.json'
)

$StateRoot = Safe-Path $GameRoot '.LotGH-English-Translation'
$TransactionRoot = Safe-Path $StateRoot 'controller-transactions'
$ActivePath = Safe-Path $TransactionRoot 'active.json'

function Read-VerifiedJournal([string]$Path) {
    Assert-Safe $Path

    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing transaction journal: $Path"
    }

    $Record = Get-Content -LiteralPath $Path -Raw |
        ConvertFrom-Json

    if ($Record.Schema -ne 2 -or
        $Record.TransactionId -notmatch '^[a-f0-9]{32}$' -or
        $Record.Status -notin @(
            'Prepared',
            'RollingBack',
            'RecoveryRequired',
            'Committed',
            'RolledBack'
        )) {
        throw 'Invalid or unsupported recovery journal.'
    }

    return $Record
}

function Assert-Records($Records) {
    $Records = @($Records)

    if ($Records.Count -ne $Targets.Count -or
        @($Records.RelativePath |
            Select-Object -Unique).Count -ne $Targets.Count) {
        throw 'Invalid recovery record count.'
    }

    foreach ($Record in $Records) {
        if ($Record.RelativePath -notin $Targets -or
            $Record.Existed -isnot [bool]) {
            throw 'Invalid recovery record.'
        }

        $null = Safe-Path $GameRoot $Record.RelativePath

        if ($Record.Existed) {
            if ($Record.SHA256 -notmatch '^[a-fA-F0-9]{64}$') {
                throw 'Invalid recovery record hash.'
            }
        }
        elseif ($Record.SHA256 -ne '') {
            throw 'Unexpected hash for absent file.'
        }
    }
}

function Get-CurrentRecords {
    foreach ($Relative in $Targets) {
        $Path = Safe-Path $GameRoot $Relative

        $Exists = Test-Path -LiteralPath $Path

        if ($Exists -and
            !(Test-Path -LiteralPath $Path -PathType Leaf)) {
            throw "Managed target is not a file: $Relative"
        }

        $Hash = if ($Exists) {
            Get-Hash $Path
        }
        else {
            ''
        }

        [pscustomobject]@{
            RelativePath = $Relative
            Existed = [bool]$Exists
            SHA256 = $Hash
        }
    }
}

function Assert-CurrentRecords($Records) {
    Assert-Records $Records

    foreach ($Record in $Records) {
        $Path = Safe-Path $GameRoot $Record.RelativePath

        if ($Record.Existed) {
            Assert-Hash $Path $Record.SHA256
        }
        elseif (Test-Path -LiteralPath $Path) {
            throw "Expected absent target: $Path"
        }
    }
}

function Get-ReconciledState {
    $Active = Read-VerifiedJournal $ActivePath

    $Work = Safe-Path $TransactionRoot $Active.TransactionId
    $JournalPath = Safe-Path $Work 'transaction.json'

    $Historical = Read-VerifiedJournal $JournalPath

    if ($Historical.TransactionId -ne $Active.TransactionId -or
        $Historical.CreatedUtc -ne $Active.CreatedUtc) {
        throw 'Transaction journal identity mismatch.'
    }

    Assert-Records $Active.Files
    Assert-Records $Historical.Files

    $ActiveRecords = ConvertTo-Json `
        -InputObject @($Active.Files) `
        -Depth 12 -Compress

    $HistoricalRecords = ConvertTo-Json `
        -InputObject @($Historical.Files) `
        -Depth 12 -Compress

    if ($ActiveRecords -cne $HistoricalRecords) {
        throw 'Transaction snapshot records disagree.'
    }

    # The historical journal is written first.
    # Only explicitly valid interrupted transitions
    # may be reconciled.

    $AllowedPrevious = @{
        Prepared = @('Prepared')
        RollingBack = @(
            'Prepared',
            'RollingBack',
            'RecoveryRequired'
        )
        RecoveryRequired = @(
            'RollingBack',
            'RecoveryRequired'
        )
        Committed = @('Prepared','Committed')
        RolledBack = @('RollingBack','RolledBack')
    }

    if ($Active.Status -notin
        $AllowedPrevious[$Historical.Status]) {
        throw 'Invalid transaction status transition.'
    }

    if ($Historical.Status -eq 'Committed') {
        Assert-Records $Historical.FinalFiles

        if ($Active.Status -eq 'Committed') {
            Assert-Records $Active.FinalFiles

            $A = ConvertTo-Json `
                -InputObject @($Active.FinalFiles) `
                -Depth 12 -Compress

            $B = ConvertTo-Json `
                -InputObject @($Historical.FinalFiles) `
                -Depth 12 -Compress

            if ($A -cne $B) {
                throw 'Committed final-state records disagree.'
            }
        }
    }

    return $Historical
}

function Read-HistoricalJournal([string]$Path) {
    Assert-Safe $Path

    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing historical transaction journal: $Path"
    }

    $Record = Get-Content -LiteralPath $Path -Raw |
        ConvertFrom-Json

    if ($Record.Schema -eq 2) {
        $Record = Read-VerifiedJournal $Path

        Assert-Records $Record.Files

        if ($Record.Status -eq 'Committed') {
            Assert-Records $Record.FinalFiles
        }

        return $Record
    }

    if ($Record.Schema -ne 1) {
        throw 'Invalid or unsupported recovery journal.'
    }

    if ($Record.TransactionId -notmatch '^[a-f0-9]{32}$') {
        throw 'Invalid historical transaction identifier.'
    }

    if ($Record.Status -notin @('Committed','RolledBack')) {
        throw 'Unfinished Schema 1 transaction requires inspection.'
    }

    if (!$Record.CreatedUtc) {
        throw 'Missing historical transaction creation time.'
    }

    Assert-Records $Record.Files

    return $Record
}

function Assert-NoUnpublishedTransaction {
    if (!(Test-Path -LiteralPath $TransactionRoot)) {
        return
    }

    foreach ($Directory in (
        Get-ChildItem -LiteralPath $TransactionRoot `
            -Directory -Force
    )) {
        if ($Directory.Name -notmatch '^[a-f0-9]{32}$') {
            throw 'Unexpected transaction directory.'
        }

        Assert-Safe $Directory.FullName

        $Path = Safe-Path `
            $Directory.FullName 'transaction.json'

        if (!(Test-Path -LiteralPath $Path -PathType Leaf)) {
            throw 'Incomplete snapshot preparation requires inspection.'
        }

        $Record = Read-HistoricalJournal $Path

        if ($Record.TransactionId -ne $Directory.Name) {
            throw 'Historical journal identity mismatch.'
        }

        if ($Record.Status -notin @('Committed','RolledBack')) {
            throw 'Unpublished transaction requires inspection.'
        }
    }
}

New-Item -ItemType Directory `
    -Path $TransactionRoot -Force | Out-Null

# Serialize transaction-journal operations independently.
# Do not acquire the component engines' operation.lock.
$JournalLockPath = Safe-Path $TransactionRoot 'journal.lock'

$JournalLock = [IO.File]::Open(
    $JournalLockPath,
    [IO.FileMode]::OpenOrCreate,
    [IO.FileAccess]::ReadWrite,
    [IO.FileShare]::None
)

try {
    if ($Action -eq 'Inspect') {
        if (!(Test-Path -LiteralPath $ActivePath)) {
            Assert-NoUnpublishedTransaction

            return [pscustomobject]@{
                Active = $false
                RecoveryRequired = $false
            }
        }

        $State = Get-ReconciledState

        return [pscustomobject]@{
            Active = $true
            RecoveryRequired = $true
            TransactionId = $State.TransactionId
            Status = $State.Status
        }
    }

    if ($Action -eq 'Begin') {
        Assert-NoUnpublishedTransaction
        if (Test-Path -LiteralPath $ActivePath) {
            throw 'An unfinished controller transaction requires recovery.'
        }

        $Id = [guid]::NewGuid().ToString('N')
        $Work = Safe-Path $TransactionRoot $Id
        $Snapshot = Safe-Path $Work 'previous-files'

        New-Item -ItemType Directory -Path $Snapshot |
            Out-Null

        $Records = @(
            foreach ($Relative in $Targets) {
                $Target = Safe-Path $GameRoot $Relative

                $Exists = Test-Path -LiteralPath $Target

                if ($Exists -and
                    !(Test-Path -LiteralPath $Target -PathType Leaf)) {
                    throw "Managed target is not a file: $Relative"
                }

                $Hash = ''

                if ($Exists) {
                    $Hash = Get-Hash $Target

                    Copy-Verified `
                        $Target `
                        (Safe-Path $Snapshot $Relative) `
                        $Hash
                }

                [pscustomobject]@{
                    RelativePath = $Relative
                    Existed = [bool]$Exists
                    SHA256 = $Hash
                }
            }
        )

        # Recheck every target before publishing the snapshot.
        foreach ($Record in $Records) {
            $Target = Safe-Path $GameRoot $Record.RelativePath

            if ($Record.Existed) {
                Assert-Hash $Target $Record.SHA256
            }
            elseif (Test-Path -LiteralPath $Target) {
                throw "Target appeared during snapshot: $Target"
            }
        }

        $State = [pscustomobject]@{
            Schema = 2
            TransactionId = $Id
            Status = 'Prepared'
            CreatedUtc = [DateTime]::UtcNow.ToString('o')
            Files = $Records
        }

        Write-Journal $State (Safe-Path $Work 'transaction.json')
        Write-Journal $State $ActivePath

        Write-Host 'CONTROLLER TRANSACTION PREPARED'
        Write-Host "Transaction: $Id"
        Write-Host "Snapshot records: $($Records.Count)"

        return
    }

    if (!(Test-Path -LiteralPath $ActivePath -PathType Leaf)) {
        throw 'No active controller transaction.'
    }

    $State = Get-ReconciledState

    $Records = @($State.Files)

    if ($Records.Count -ne $Targets.Count) {
        throw 'Unexpected snapshot record count.'
    }

    if (@($Records.RelativePath |
        Select-Object -Unique).Count -ne $Targets.Count) {
        throw 'Duplicate snapshot records.'
    }

    $Work = Safe-Path $TransactionRoot $State.TransactionId
    $Snapshot = Safe-Path $Work 'previous-files'
    $Journal = Safe-Path $Work 'transaction.json'

    foreach ($Record in $Records) {
        if ($Record.RelativePath -notin $Targets -or
            $Record.Existed -isnot [bool]) {
            throw 'Invalid snapshot record.'
        }

        $null = Safe-Path $GameRoot $Record.RelativePath

        if ($Record.Existed) {
            if ($Record.SHA256 -notmatch '^[A-Fa-f0-9]{64}$') {
                throw 'Invalid snapshot hash.'
            }

            Assert-Hash `
                (Safe-Path $Snapshot $Record.RelativePath) `
                $Record.SHA256
        }
    }

    if ($Action -eq 'Recover') {
        if ($State.Status -eq 'Committed') {
            Assert-CurrentRecords $State.FinalFiles

            Write-Journal $State $ActivePath

            Remove-Item -LiteralPath $ActivePath

            Write-Host 'INTERRUPTED COMMIT FINALIZED'
            return
        }

        if ($State.Status -eq 'RolledBack') {
            Assert-CurrentRecords $State.Files

            Write-Journal $State $ActivePath

            Remove-Item -LiteralPath $ActivePath

            Write-Host 'INTERRUPTED ROLLBACK FINALIZED'
            return
        }

        $Action = 'Rollback'
    }

    if ($Action -eq 'Commit') {
        if ($State.Status -ne 'Prepared') {
            throw 'Only a prepared transaction may be committed.'
        }

        # The controller has verified the intended configuration.
        # Persist its exact resulting file state before finalization.

        $FinalRecords = @(Get-CurrentRecords)

        Assert-CurrentRecords $FinalRecords

        $State | Add-Member `
            -NotePropertyName FinalFiles `
            -NotePropertyValue $FinalRecords `
            -Force

        $State.Status = 'Committed'

        Write-Journal $State $Journal
        Write-Journal $State $ActivePath

        Remove-Item -LiteralPath $ActivePath

        Write-Host 'CONTROLLER TRANSACTION COMMITTED'
        Write-Host "Snapshot retained: $Snapshot"

        return
    }

    if ($Action -eq 'Rollback') {
        if ($State.Status -in @('Committed','RolledBack')) {
            throw 'A finalized transaction cannot be rolled back automatically.'
        }

        $State.Status = 'RollingBack'

        Write-Journal $State $Journal
        Write-Journal $State $ActivePath

        # Validate the COMPLETE snapshot before changing any managed file.
        # This prevents partial restoration when a later backup is corrupt.

        Write-Host 'PREFLIGHT: VERIFYING ALL SNAPSHOT RECORDS'

        if ($Records.Count -ne $Targets.Count -or
            @($Records.RelativePath | Select-Object -Unique).Count -ne $Targets.Count) {
            throw 'Snapshot preflight record count invalid.'
        }

        foreach ($Record in $Records) {
            if ($Record.RelativePath -notin $Targets -or
                $Record.Existed -isnot [bool]) {
                throw 'Invalid snapshot preflight record.'
            }

            $Target = Safe-Path $GameRoot $Record.RelativePath

            if ($Record.Existed) {
                $SnapshotFile = Safe-Path $Snapshot $Record.RelativePath

                if ($Record.SHA256 -notmatch '^[a-fA-F0-9]{64}$') {
                    throw 'Invalid snapshot preflight hash.'
                }

                Assert-Hash $SnapshotFile $Record.SHA256
            }
            else {
                $SnapshotFile = Safe-Path $Snapshot $Record.RelativePath

                if (Test-Path -LiteralPath $SnapshotFile) {
                    throw 'Unexpected snapshot file for originally absent target.'
                }
            }
        }

        Write-Host "PREFLIGHT COMPLETE: $($Records.Count)/$($Records.Count) PASS"

        $Failures = @()

        # All snapshot records have been verified.
        # Restoration may now begin.
        foreach ($Record in $Records) {
            try {
                $Target = Safe-Path $GameRoot $Record.RelativePath

                if ($Record.Existed) {
                    Copy-Verified `
                        (Safe-Path $Snapshot $Record.RelativePath) `
                        $Target `
                        $Record.SHA256
                }
                else {
                    if (Test-Path -LiteralPath $Target) {
                        if (!(Test-Path -LiteralPath $Target -PathType Leaf)) {
                            throw 'Rollback target is not a file.'
                        }

                        Remove-Item -LiteralPath $Target -Force
                    }

                    if (Test-Path -LiteralPath $Target) {
                        throw 'Could not restore absent-file state.'
                    }
                }

                Write-Host "ROLLBACK VERIFIED: $($Record.RelativePath)"
            }
            catch {
                $Failures += "$($Record.RelativePath): $($_.Exception.Message)"
            }
        }

        if ($Failures.Count -gt 0) {
            $State.Status = 'RecoveryRequired'

            Write-Journal $State $Journal
            Write-Journal $State $ActivePath

            foreach ($Failure in $Failures) {
                Write-Host "ROLLBACK FAILURE: $Failure"
            }

            throw 'Controller rollback incomplete. Recovery required.'
        }

        Assert-CurrentRecords $Records

        $State.Status = 'RolledBack'

        Write-Journal $State $Journal
        Write-Journal $State $ActivePath

        Remove-Item -LiteralPath $ActivePath

        Write-Host 'CONTROLLER TRANSACTION ROLLBACK SUCCESSFUL'
        Write-Host "Snapshot retained: $Snapshot"
    }
}
finally {
    $JournalLock.Dispose()
}
