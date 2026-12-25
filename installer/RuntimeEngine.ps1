param(
    [Parameter(Mandatory)]
    [ValidateSet('Offline','Online','Restore')]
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

$Expected = [ordered]@{
    'xlive.dll' = '2239E7C6D22ACE00ED44F48518CEBCD31DEAC2C6E07629DECF98A3899690EA25'
    'xlive.ini' = 'CCA83121E9425941359E3633D582D6FDAAA9945049BC4731E1A2257208334834'
}

function Get-Hash([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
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

function Assert-Hash([string]$Path,[string]$Hash) {
    Assert-Safe $Path

    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing file: $Path"
    }

    if ((Get-Hash $Path) -ne $Hash) {
        throw "Hash mismatch: $Path"
    }
}

function Copy-Verified(
    [string]$Source,
    [string]$Destination,
    [string]$Hash
) {
    Assert-Hash $Source $Hash
    Assert-Safe $Destination

    Copy-Item -LiteralPath $Source `
        -Destination $Destination -Force

    Assert-Hash $Destination $Hash
}

function Write-State($State,[string]$Path) {
    Assert-Safe $Path

    $Temp = "$Path.new-$([guid]::NewGuid().ToString('N'))"

    $State | ConvertTo-Json -Depth 8 |
        Set-Content -LiteralPath $Temp -Encoding UTF8

    if (Test-Path -LiteralPath $Path) {
        $Previous = "$Path.previous-$([guid]::NewGuid().ToString('N'))"

        [IO.File]::Replace($Temp,$Path,$Previous)
    }
    else {
        [IO.File]::Move($Temp,$Path)
    }
}

$GameRoot = [IO.Path]::GetFullPath($GameRoot)

if (!(Test-Path -LiteralPath $GameRoot -PathType Container)) {
    throw 'Game directory missing.'
}

Assert-Safe $GameRoot

$RuntimeSource = Join-Path $PackageRoot 'dependencies\XLiveLess'
$StateRoot = Join-Path $GameRoot '.LotGH-English-Translation'
$RuntimeRoot = Join-Path $StateRoot 'runtime'
$StatePath = Join-Path $RuntimeRoot 'runtime-state.json'

Assert-Safe $RuntimeRoot
Assert-Safe $StatePath

New-Item -ItemType Directory -Path $RuntimeRoot -Force |
    Out-Null

$LockPath = Join-Path $StateRoot 'operation.lock'
Assert-Safe $LockPath

$Lock = [IO.File]::Open(
    $LockPath,
    [IO.FileMode]::OpenOrCreate,
    [IO.FileAccess]::ReadWrite,
    [IO.FileShare]::None
)

try {
    $State = $null

    if (Test-Path -LiteralPath $StatePath) {
        $State = Get-Content -LiteralPath $StatePath -Raw |
            ConvertFrom-Json

        if ($State.Schema -ne 1 -or
            $State.BackupId -notmatch '^[a-f0-9]{32}$' -or
            $State.Status -notin @(
                'Applying','Offline','Online','Restoring'
            )) {
            throw 'Invalid runtime state.'
        }

        $Names = @($State.Files | ForEach-Object { $_.Name })

        if ($Names.Count -ne 2 -or
            @($Names | Select-Object -Unique).Count -ne 2 -or
            @($Names | Where-Object {
                $_ -notin @('xlive.dll','xlive.ini')
            }).Count -ne 0) {
            throw 'Invalid runtime file records.'
        }

        $Backup = Join-Path $RuntimeRoot $State.BackupId

        foreach ($Record in $State.Files) {
            if ($Record.Existed -isnot [bool]) {
                throw 'Invalid backup existence record.'
            }

            if ($Record.Existed) {
                if ($Record.OriginalSHA256 -notmatch '^[A-Fa-f0-9]{64}$') {
                    throw 'Invalid runtime backup hash.'
                }

                Assert-Hash `
                    (Join-Path $Backup $Record.Name) `
                    $Record.OriginalSHA256
            }
        }
    }

    foreach ($Name in $Expected.Keys) {
        $Target = Join-Path $GameRoot $Name
        Assert-Safe $Target

        if ((Test-Path -LiteralPath $Target) -and
            !(Test-Path -LiteralPath $Target -PathType Leaf)) {
            throw "Runtime target is not a file: $Name"
        }
    }

    if ($Action -eq 'Restore' -and !$State) {
        Write-Host 'No managed runtime configuration to restore.'
        return
    }

    if ($Action -eq 'Offline') {
        foreach ($Name in $Expected.Keys) {
            Assert-Hash `
                (Join-Path $RuntimeSource $Name) `
                $Expected[$Name]
        }
    }

    if (!$State) {
        $BackupId = [guid]::NewGuid().ToString('N')
        $Backup = Join-Path $RuntimeRoot $BackupId

        New-Item -ItemType Directory -Path $Backup |
            Out-Null

        $Records = @(
            foreach ($Name in $Expected.Keys) {
                $Target = Join-Path $GameRoot $Name

                $Exists = Test-Path -LiteralPath $Target -PathType Leaf
                $Hash = ''

                if ($Exists) {
                    $Hash = Get-Hash $Target

                    Copy-Verified `
                        $Target `
                        (Join-Path $Backup $Name) `
                        $Hash
                }

                [ordered]@{
                    Name = $Name
                    Existed = [bool]$Exists
                    OriginalSHA256 = $Hash
                }
            }
        )

        $State = [pscustomobject]@{
            Schema = 1
            BackupId = $BackupId
            Status = 'Applying'
            Files = $Records
        }

        Write-State $State $StatePath
    }

    # Reject unexpected external changes before modifying anything.
    foreach ($Record in $State.Files) {
        $Target = Join-Path $GameRoot $Record.Name

        if (Test-Path -LiteralPath $Target -PathType Leaf) {
            $Hash = Get-Hash $Target

            $Allowed = @($Expected[$Record.Name])

            if ($Record.Existed) {
                $Allowed += $Record.OriginalSHA256
            }

            if ($Hash -notin $Allowed) {
                throw "Unexpected external runtime modification: $($Record.Name)"
            }
        }
    }

    if ($Action -eq 'Offline') {
        $State.Status = 'Applying'
        Write-State $State $StatePath

        foreach ($Name in $Expected.Keys) {
            Copy-Verified `
                (Join-Path $RuntimeSource $Name) `
                (Join-Path $GameRoot $Name) `
                $Expected[$Name]

            Write-Host "OFFLINE FILE INSTALLED: $Name"
        }

        $State.Status = 'Offline'
        Write-State $State $StatePath

        Write-Host 'OFFLINE RUNTIME CONFIGURATION SUCCESSFUL'
    }

    if ($Action -eq 'Online') {
        $State.Status = 'Applying'
        Write-State $State $StatePath

        foreach ($Name in $Expected.Keys) {
            $Target = Join-Path $GameRoot $Name

            if (Test-Path -LiteralPath $Target -PathType Leaf) {
                Remove-Item -LiteralPath $Target -Force
            }

            if (Test-Path -LiteralPath $Target) {
                throw "Could not remove runtime override: $Name"
            }

            Write-Host "LOCAL RUNTIME OVERRIDE ABSENT: $Name"
        }

        $State.Status = 'Online'
        Write-State $State $StatePath

        Write-Host 'ONLINE RUNTIME FILE PREPARATION SUCCESSFUL'
        Write-Host 'Interactive GFWL Enabler must be handled separately.'
    }

    if ($Action -eq 'Restore') {
        $State.Status = 'Restoring'
        Write-State $State $StatePath

        foreach ($Record in $State.Files) {
            $Target = Join-Path $GameRoot $Record.Name

            if ($Record.Existed) {
                Copy-Verified `
                    (Join-Path $Backup $Record.Name) `
                    $Target `
                    $Record.OriginalSHA256

                Write-Host "ORIGINAL RUNTIME RESTORED: $($Record.Name)"
            }
            else {
                if (Test-Path -LiteralPath $Target -PathType Leaf) {
                    Remove-Item -LiteralPath $Target -Force
                }

                if (Test-Path -LiteralPath $Target) {
                    throw "Runtime removal failed: $($Record.Name)"
                }

                Write-Host "ADDED RUNTIME REMOVED: $($Record.Name)"
            }
        }

        Remove-Item -LiteralPath $StatePath

        Write-Host 'ORIGINAL RUNTIME CONFIGURATION RESTORED'
        Write-Host "Runtime backups retained: $Backup"
    }
}
finally {
    $Lock.Dispose()
}
