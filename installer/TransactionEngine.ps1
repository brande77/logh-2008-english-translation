param(
    [Parameter(Mandatory)]
    [ValidateSet('Install','Restore','Repair')]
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

function Get-Hash([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Assert-Hash(
    [string]$Path,
    [string]$Expected
) {
    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing file: $Path"
    }

    if ((Get-Hash $Path) -ne $Expected) {
        throw "Hash verification failed: $Path"
    }
}

function Safe-Path(
    [string]$Base,
    [string]$Relative
) {
    if ($Relative -notmatch '^data\\[A-Za-z0-9_\\-]+\.(arc|mvx)$') {
        throw "Unsupported relative path: $Relative"
    }

    $Base = [IO.Path]::GetFullPath($Base).TrimEnd('\')
    $Full = [IO.Path]::GetFullPath(
        (Join-Path $Base $Relative)
    )

    if (!$Full.StartsWith(
        "$Base\",
        [StringComparison]::OrdinalIgnoreCase
    )) {
        throw 'Path escapes permitted directory.'
    }

    $Current = $Full

    while ($Current) {
        if (Test-Path -LiteralPath $Current) {
            $Item = Get-Item -LiteralPath $Current -Force

            if ($Item.Attributes -band
                [IO.FileAttributes]::ReparsePoint) {
                throw "Reparse point not supported: $Current"
            }
        }

        $Parent = Split-Path $Current -Parent

        if (!$Parent -or $Parent -eq $Current) {
            break
        }

        $Current = $Parent
    }

    return $Full
}

function Copy-Verified(
    [string]$Source,
    [string]$Destination,
    [string]$Expected
) {
    Assert-Hash $Source $Expected

    New-Item -ItemType Directory `
        -Path (Split-Path $Destination -Parent) `
        -Force | Out-Null

    Copy-Item -LiteralPath $Source `
        -Destination $Destination -Force

    Assert-Hash $Destination $Expected
}

function Write-State($Data, [string]$Path) {
    $Temporary = "$Path.new"

    $Data | ConvertTo-Json -Depth 8 |
        Set-Content -LiteralPath $Temporary -Encoding UTF8

    if (Test-Path -LiteralPath $Path) {
        $PreviousState = "$Path.previous-$([guid]::NewGuid().ToString('N'))"
        [IO.File]::Replace($Temporary,$Path,$PreviousState)
    } else {
        [IO.File]::Move($Temporary,$Path)
    }
}

$GameRoot = [IO.Path]::GetFullPath($GameRoot).TrimEnd('\')

if (!(Test-Path -LiteralPath $GameRoot -PathType Container)) {
    throw 'Game directory does not exist.'
}

$Manifest = @(
    Import-Csv -LiteralPath (
        Join-Path $PackageRoot 'manifests\binary-patches.csv'
    )
)

if ($Manifest.Count -ne 47) {
    throw 'Invalid translation manifest.'
}

if (@($Manifest | Group-Object RelativePath |
    Where-Object Count -gt 1).Count -gt 0) {
    throw 'Duplicate manifest paths.'
}

foreach ($Row in $Manifest) {
    $null = Safe-Path $GameRoot $Row.RelativePath

    foreach ($Hash in @(
        $Row.OriginalSHA256,
        $Row.FinalSHA256
    )) {
        if ($Hash -notmatch '^[A-Fa-f0-9]{64}$') {
            throw 'Invalid manifest hash.'
        }
    }
}

$StateRoot = Join-Path $GameRoot '.LotGH-English-Translation'
$StatePath = Join-Path $StateRoot 'current-install.json'

# Reject redirected state directories.
$Check = $StateRoot

while ($Check) {
    if (Test-Path -LiteralPath $Check) {
        if ((Get-Item -LiteralPath $Check -Force).Attributes -band
            [IO.FileAttributes]::ReparsePoint) {
            throw "Unsafe state directory: $Check"
        }
    }

    $Parent = Split-Path $Check -Parent

    if (!$Parent -or $Parent -eq $Check) {
        break
    }

    $Check = $Parent
}

New-Item -ItemType Directory -Path $StateRoot -Force |
    Out-Null

$LockPath = Join-Path $StateRoot 'operation.lock'

if (Test-Path -LiteralPath $LockPath) {
    if ((Get-Item -LiteralPath $LockPath -Force).Attributes -band
        [IO.FileAttributes]::ReparsePoint) {
        throw 'Unsafe operation lock.'
    }
}

$Lock = [IO.File]::Open(
    $LockPath,
    [IO.FileMode]::OpenOrCreate,
    [IO.FileAccess]::ReadWrite,
    [IO.FileShare]::None
)

try {
    if ($Action -eq 'Install') {

        if (Test-Path -LiteralPath $StatePath) {
            throw 'Existing installation or recovery record found.'
        }

        Write-Host 'Verifying original Japanese archives...'

        foreach ($Row in $Manifest) {
            Assert-Hash `
                (Safe-Path $GameRoot $Row.RelativePath) `
                $Row.OriginalSHA256
        }

        $TransactionId = [guid]::NewGuid().ToString('N')
        $Transaction = Join-Path $StateRoot $TransactionId
        $Backup = Join-Path $Transaction 'originals'
        $Prepared = Join-Path $Transaction 'prepared'

        New-Item -ItemType Directory -Path $Backup -Force |
            Out-Null

        Write-Host 'Creating verified original backups...'

        foreach ($Row in $Manifest) {
            Copy-Verified `
                (Safe-Path $GameRoot $Row.RelativePath) `
                (Safe-Path $Backup $Row.RelativePath) `
                $Row.OriginalSHA256
        }

        Write-Host 'Preparing translated archives...'

        & (Join-Path $PackageRoot 'installer\PatchEngine.ps1') `
            -PackageRoot $PackageRoot `
            -OriginalRoot $Backup `
            -OutputRoot $Prepared

        foreach ($Row in $Manifest) {
            Assert-Hash `
                (Safe-Path $Prepared $Row.RelativePath) `
                $Row.FinalSHA256
        }

        $State = [ordered]@{
            Schema = 1
            TransactionId = $TransactionId
            Status = 'Installing'
            CreatedAt = (Get-Date).ToString('o')
        }

        # Persist recovery information before changing game files.
        Write-State $State $StatePath

        try {
            foreach ($Row in $Manifest) {
                $Target = Safe-Path $GameRoot $Row.RelativePath

                Assert-Hash $Target $Row.OriginalSHA256

                Copy-Verified `
                    (Safe-Path $Prepared $Row.RelativePath) `
                    $Target `
                    $Row.FinalSHA256

                Write-Host "INSTALLED: $($Row.RelativePath)"
            }

            $State.Status = 'Installed'
            Write-State $State $StatePath

            Write-Host 'INSTALLATION SUCCESSFUL'
        }
        catch {
            $InstallError = $_

            Write-Host 'Installation failed. Restoring originals.'

            foreach ($Row in $Manifest) {
                Copy-Verified `
                    (Safe-Path $Backup $Row.RelativePath) `
                    (Safe-Path $GameRoot $Row.RelativePath) `
                    $Row.OriginalSHA256
            }

            $State.Status = 'RolledBack'
            Write-State $State $StatePath

            Remove-Item -LiteralPath $StatePath

            throw $InstallError
        }
    }

    if ($Action -eq 'Repair') {

        if (!(Test-Path -LiteralPath $StatePath -PathType Leaf)) {
            throw 'No managed installation found.'
        }

        if ((Get-Item -LiteralPath $StatePath -Force).Attributes -band
            [IO.FileAttributes]::ReparsePoint) {
            throw 'Unsafe installation record.'
        }

        $State = Get-Content -LiteralPath $StatePath -Raw |
            ConvertFrom-Json

        if ($State.Schema -ne 1 -or
            $State.TransactionId -notmatch '^[a-f0-9]{32}$') {
            throw 'Invalid installation record.'
        }

        if ($State.Status -ne 'Installed') {
            throw 'Recover the interrupted operation before repairing.'
        }

        $Transaction = Join-Path $StateRoot $State.TransactionId
        $Backup = Join-Path $Transaction 'originals'

        Write-Host 'Verifying original backups...'

        foreach ($Row in $Manifest) {
            Assert-Hash `
                (Safe-Path $Backup $Row.RelativePath) `
                $Row.OriginalSHA256
        }

        $RepairPlan = @(
            foreach ($Row in $Manifest) {
                $Target = Safe-Path $GameRoot $Row.RelativePath

                if (!(Test-Path -LiteralPath $Target -PathType Leaf)) {
                    Write-Host "MISSING: $($Row.RelativePath)"
                    $Row
                }
                elseif ((Get-Hash $Target) -ne $Row.FinalSHA256) {
                    Write-Host "DAMAGED OR MODIFIED: $($Row.RelativePath)"
                    $Row
                }
            }
        )

        if ($RepairPlan.Count -eq 0) {
            Write-Host 'All translation files already verified.'
            return
        }

        $RepairId = [guid]::NewGuid().ToString('N')
        $RepairRoot = Join-Path $Transaction "repair-$RepairId"
        $Prepared = Join-Path $RepairRoot 'prepared'
        $Preserved = Join-Path $RepairRoot 'previous-files'

        New-Item -ItemType Directory -Path $RepairRoot |
            Out-Null

        Write-Host 'Reconstructing verified English files...'

        & (Join-Path $PackageRoot 'installer\PatchEngine.ps1') `
            -PackageRoot $PackageRoot `
            -OriginalRoot $Backup `
            -OutputRoot $Prepared

        foreach ($Row in $RepairPlan) {
            Assert-Hash `
                (Safe-Path $Prepared $Row.RelativePath) `
                $Row.FinalSHA256
        }

        $Previous = @{}

        foreach ($Row in $RepairPlan) {
            $Target = Safe-Path $GameRoot $Row.RelativePath

            if (Test-Path -LiteralPath $Target -PathType Leaf) {
                $Previous[$Row.RelativePath] = @{
                    Existed = $true
                    Hash = Get-Hash $Target
                }

                Copy-Verified `
                    $Target `
                    (Safe-Path $Preserved $Row.RelativePath) `
                    $Previous[$Row.RelativePath].Hash
            }
            else {
                $Previous[$Row.RelativePath] = @{
                    Existed = $false
                    Hash = $null
                }
            }
        }

        $State.Status = 'Repairing'
        Write-State $State $StatePath

        try {
            foreach ($Row in $RepairPlan) {
                Copy-Verified `
                    (Safe-Path $Prepared $Row.RelativePath) `
                    (Safe-Path $GameRoot $Row.RelativePath) `
                    $Row.FinalSHA256

                Write-Host "REPAIRED: $($Row.RelativePath)"
            }

            foreach ($Row in $Manifest) {
                Assert-Hash `
                    (Safe-Path $GameRoot $Row.RelativePath) `
                    $Row.FinalSHA256
            }

            $State.Status = 'Installed'
            Write-State $State $StatePath

            Write-Host "REPAIR SUCCESSFUL: $($RepairPlan.Count) files"
            Write-Host "Previous modified files retained: $Preserved"
        }
        catch {
            $RepairFailure = $_
            $RollbackFailures = @()

            Write-Host 'REPAIR FAILED. RESTORING PREVIOUS FILES.'

            foreach ($Row in $RepairPlan) {
                try {
                    $Target = Safe-Path $GameRoot $Row.RelativePath
                    $PreviousFile = $Previous[$Row.RelativePath]

                    if ($PreviousFile.Existed) {
                        Copy-Verified `
                            (Safe-Path $Preserved $Row.RelativePath) `
                            $Target `
                            $PreviousFile.Hash

                        Write-Host "ROLLBACK RESTORED: $($Row.RelativePath)"
                    }
                    else {
                        if (Test-Path -LiteralPath $Target -PathType Leaf) {
                            Remove-Item -LiteralPath $Target -Force
                        }

                        if (Test-Path -LiteralPath $Target) {
                            throw 'Could not remove newly created file.'
                        }

                        Write-Host "ROLLBACK REMOVED: $($Row.RelativePath)"
                    }
                }
                catch {
                    $RollbackFailures +=
                        "$($Row.RelativePath): $($_.Exception.Message)"
                }
            }

            if ($RollbackFailures.Count -eq 0) {
                $State.Status = 'Installed'
                Write-State $State $StatePath

                Write-Host 'REPAIR ROLLBACK SUCCESSFUL'
                Write-Host 'Previous installation state restored.'

                throw $RepairFailure
            }
            else {
                Write-Host 'REPAIR ROLLBACK INCOMPLETE.'

                foreach ($Failure in $RollbackFailures) {
                    Write-Host "ROLLBACK FAILURE: $Failure"
                }

                $State.Status = 'Repairing'
                Write-State $State $StatePath

                throw 'Repair and rollback failed. Recovery is required.'
            }
        }
    }
    if ($Action -eq 'Restore') {

        if (!(Test-Path -LiteralPath $StatePath -PathType Leaf)) {
            throw 'No managed installation found.'
        }

        if ((Get-Item -LiteralPath $StatePath -Force).Attributes -band
            [IO.FileAttributes]::ReparsePoint) {
            throw 'Unsafe installation record.'
        }

        $State = Get-Content -LiteralPath $StatePath -Raw |
            ConvertFrom-Json

        if ($State.Schema -ne 1 -or
            $State.TransactionId -notmatch '^[a-f0-9]{32}$') {
            throw 'Invalid installation record.'
        }

        if ($State.Status -notin @(
            'Installed','Installing','Restoring','RolledBack','Repairing'
        )) {
            throw 'Unsupported installation state.'
        }

        $Backup = Join-Path (
            Join-Path $StateRoot $State.TransactionId
        ) 'originals'

        Write-Host 'Verifying all original backups...'

        foreach ($Row in $Manifest) {
            Assert-Hash `
                (Safe-Path $Backup $Row.RelativePath) `
                $Row.OriginalSHA256

            $Target = Safe-Path $GameRoot $Row.RelativePath

            if (Test-Path -LiteralPath $Target) {
                $Hash = Get-Hash $Target

                if ($State.Status -eq 'Installed' -and
                    $Hash -notin @(
                        $Row.OriginalSHA256,
                        $Row.FinalSHA256
                    )) {
                    throw "Unexpected external modification: $($Row.RelativePath)"
                }
            }
        }

        $State.Status = 'Restoring'
        Write-State $State $StatePath

        foreach ($Row in $Manifest) {
            Copy-Verified `
                (Safe-Path $Backup $Row.RelativePath) `
                (Safe-Path $GameRoot $Row.RelativePath) `
                $Row.OriginalSHA256

            Write-Host "RESTORED: $($Row.RelativePath)"
        }

        Remove-Item -LiteralPath $StatePath

        Write-Host 'RESTORATION SUCCESSFUL'
        Write-Host "Original backups retained: $Backup"
    }
}
finally {
    $Lock.Dispose()
}
