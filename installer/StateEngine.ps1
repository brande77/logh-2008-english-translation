param(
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

$GameRoot = [IO.Path]::GetFullPath($GameRoot)

$StateRoot = Join-Path $GameRoot '.LotGH-English-Translation'
$StatePath = Join-Path $StateRoot 'current-install.json'

Assert-Safe $StatePath

if (!(Test-Path -LiteralPath $StatePath)) {
    return [pscustomobject]@{
        Classification = 'NoActiveInstallation'
        MaintenanceAllowed = $false
        BackupVerified = $false
    }
}

$State = Get-Content -LiteralPath $StatePath -Raw |
    ConvertFrom-Json

if ($State.PSObject.Properties.Name -contains 'BackupDirectory') {
    return [pscustomobject]@{
        Classification = 'LegacyInstallation'
        MaintenanceAllowed = $false
        BackupVerified = $false
    }
}

if ($State.Schema -ne 1 -or
    $State.TransactionId -notmatch '^[a-f0-9]{32}$') {
    throw 'Invalid or unsupported installation record.'
}

if ($State.Status -notin @(
    'Installed',
    'Installing',
    'Restoring',
    'Repairing',
    'RolledBack'
)) {
    throw 'Unsupported transaction status.'
}

$Manifest = @(Import-Csv -LiteralPath (
    Join-Path $PackageRoot 'manifests\binary-patches.csv'
))

if ($Manifest.Count -ne 47) {
    throw 'Invalid release manifest.'
}

if (@($Manifest | Group-Object RelativePath |
    Where-Object Count -gt 1).Count -ne 0) {
    throw 'Duplicate manifest entries.'
}

$Backup = Join-Path (
    Join-Path $StateRoot $State.TransactionId
) 'originals'

Assert-Safe $Backup

foreach ($Row in $Manifest) {
    if ($Row.RelativePath -notmatch
        '^data\\[A-Za-z0-9_\\-]+\.(arc|mvx)$') {
        throw 'Unsafe manifest path.'
    }

    $File = Join-Path $Backup $Row.RelativePath

    Assert-Safe $File

    if (!(Test-Path -LiteralPath $File -PathType Leaf)) {
        throw "Missing original backup: $($Row.RelativePath)"
    }

    if ((Get-FileHash -LiteralPath $File).Hash `
        -ne $Row.OriginalSHA256) {
        throw "Original backup hash mismatch: $($Row.RelativePath)"
    }
}

[pscustomobject]@{
    Classification = 'VerifiedManagedInstallation'
    MaintenanceAllowed = $true
    BackupVerified = $true
    TransactionId = $State.TransactionId
    Status = $State.Status
    RecoveryRequired = ($State.Status -ne 'Installed')
    BackupDirectory = $Backup
}
