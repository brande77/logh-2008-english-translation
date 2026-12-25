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

$JapaneseHash = 'FCC4FC39C862F84586E4E185EE485A69B0487B7C9578D0CEFDD548EDE7B3891D'
$EnglishHash = 'F8137EA2FDA08B9DCAFC47679D4E12C223032744115DBF7D7DD728F240371C6D'
$PatchHash = 'A669C67C9C07A83133303EF46132B252DDE63729ACDB68A2A3BD3C7B30CEC59C'
$PatcherHash = '9703C694B5955C576D9F0E26E98B60941F0BBB53B382B1F1988D75D461E580CB'

function Assert-Safe([string]$Path) {
    $Current = [IO.Path]::GetFullPath($Path)

    while ($Current) {
        if (Test-Path -LiteralPath $Current) {
            $Item = Get-Item -LiteralPath $Current -Force

            if ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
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

function Get-Hash([string]$Path) {
    Assert-Safe $Path

    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing file: $Path"
    }

    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Assert-Hash([string]$Path,[string]$Expected) {
    if ((Get-Hash $Path) -ne $Expected) {
        throw "Hash mismatch: $Path"
    }
}

function Assert-GameClosed {
    if (Get-Process -Name 'ginei','GinLauncher' `
        -ErrorAction SilentlyContinue) {
        throw 'Close the game and launcher before continuing.'
    }
}

$GameRoot = [IO.Path]::GetFullPath($GameRoot).TrimEnd('\')
$PackageRoot = [IO.Path]::GetFullPath($PackageRoot).TrimEnd('\')

# Public installer accepts the selected game directory; path safety and executable hash checks remain mandatory.

Assert-Safe $GameRoot
Assert-Safe $PackageRoot
Assert-GameClosed

if (!(Test-Path -LiteralPath $GameRoot -PathType Container)) {
    throw 'Game directory missing.'
}

$Target = Join-Path $GameRoot 'ginei.exe'
$StateRoot = Join-Path $GameRoot '.LotGH-English-Translation'
$ExeRoot = Join-Path $StateRoot 'executable'
$Backup = Join-Path $ExeRoot 'ginei-original.exe'
$LockPath = Join-Path $StateRoot 'operation.lock'

$Patch = Join-Path $PackageRoot 'payload\executable\ginei.exe.hdiff'
$Patcher = Join-Path $PackageRoot 'dependencies\HDiffPatch\hpatchz.exe'

foreach ($Path in @(
    $Target,$StateRoot,$ExeRoot,$Backup,$LockPath
)) {
    Assert-Safe $Path
}

New-Item -ItemType Directory -Path $ExeRoot -Force |
    Out-Null

$Lock = [IO.File]::Open(
    $LockPath,
    [IO.FileMode]::OpenOrCreate,
    [IO.FileAccess]::ReadWrite,
    [IO.FileShare]::None
)

try {
    Assert-GameClosed

    $CurrentHash = ''

    if (Test-Path -LiteralPath $Target) {
        $CurrentHash = Get-Hash $Target
    }

    $HasBackup = Test-Path -LiteralPath $Backup

    if ($HasBackup) {
        Assert-Hash $Backup $JapaneseHash
        Write-Host 'Original executable backup: VERIFIED'
    }

    if (!$HasBackup) {
        if ($CurrentHash -ne $JapaneseHash) {
            throw 'Verified original executable backup is unavailable.'
        }

        if ($Action -ne 'Offline') {
            Write-Host 'Original Japanese executable already present.'
            return
        }
    }

    if ($Action -eq 'Offline') {
        Assert-Hash $Patch $PatchHash
        Assert-Hash $Patcher $PatcherHash

        if (!$HasBackup) {
            $BackupTemp = "$Backup.new-$([guid]::NewGuid().ToString('N'))"

            Copy-Item -LiteralPath $Target -Destination $BackupTemp

            Assert-Hash $BackupTemp $JapaneseHash

            [IO.File]::Move($BackupTemp,$Backup)

            Assert-Hash $Backup $JapaneseHash

            Write-Host 'Original executable backup created.'
        }

        $DesiredHash = $EnglishHash
    }
    else {
        $DesiredHash = $JapaneseHash
    }

    if ($CurrentHash -eq $DesiredHash) {
        Write-Host "Executable already correct: $Action"
        return
    }

    $OperationId = [guid]::NewGuid().ToString('N')
    $Work = Join-Path $ExeRoot $OperationId

    Assert-Safe $Work

    New-Item -ItemType Directory -Path $Work | Out-Null

    $Prepared = Join-Path $Work 'prepared.exe'
    $Previous = Join-Path $Work 'previous.exe'
    $AtomicBackup = Join-Path $Work 'replaced.exe'

    if ($CurrentHash) {
        Copy-Item -LiteralPath $Target -Destination $Previous
        Assert-Hash $Previous $CurrentHash
    }

    if ($Action -eq 'Offline') {
        Assert-Hash $Backup $JapaneseHash

        & $Patcher $Backup $Patch $Prepared

        if ($LASTEXITCODE -ne 0) {
            throw "Executable patch application failed: $LASTEXITCODE"
        }
    }
    else {
        Copy-Item -LiteralPath $Backup -Destination $Prepared
    }

    Assert-Hash $Prepared $DesiredHash

    Write-Host 'Prepared executable: VERIFIED'

    $Journal = [ordered]@{
        Schema = 1
        Action = $Action
        Status = 'Prepared'
        PreviousExisted = [bool]$CurrentHash
        PreviousSHA256 = $CurrentHash
        DesiredSHA256 = $DesiredHash
        OperationId = $OperationId
    }

    $JournalPath = Join-Path $Work 'operation.json'

    $Journal | ConvertTo-Json |
        Set-Content -LiteralPath $JournalPath -Encoding UTF8

    $Changed = $false

    try {
        Assert-GameClosed

        if ($CurrentHash) {
            Assert-Hash $Target $CurrentHash

            [IO.File]::Replace(
                $Prepared,
                $Target,
                $AtomicBackup
            )
        }
        else {
            if (Test-Path -LiteralPath $Target) {
                throw 'Executable appeared during preparation.'
            }

            [IO.File]::Move($Prepared,$Target)
        }

        $Changed = $true

        Assert-Hash $Target $DesiredHash

        $Journal.Status = 'Completed'

        $Journal | ConvertTo-Json |
            Set-Content -LiteralPath $JournalPath -Encoding UTF8

        Write-Host "EXECUTABLE CONFIGURATION SUCCESSFUL: $Action"
        Write-Host "Installed SHA256: $DesiredHash"
        Write-Host "Original backup retained: $Backup"
    }
    catch {
        $Failure = $_

        if ($Changed) {
            try {
                if ($CurrentHash) {
                    Assert-Hash $Previous $CurrentHash

                    $Rollback = Join-Path $Work 'rollback.exe'

                    Copy-Item -LiteralPath $Previous -Destination $Rollback

                    if (Test-Path -LiteralPath $Target) {
                        [IO.File]::Replace(
                            $Rollback,
                            $Target,
                            (Join-Path $Work 'failed.exe')
                        )
                    }
                    else {
                        [IO.File]::Move($Rollback,$Target)
                    }

                    Assert-Hash $Target $CurrentHash
                }
                else {
                    Remove-Item -LiteralPath $Target -Force

                    if (Test-Path -LiteralPath $Target) {
                        throw 'Could not restore missing-file state.'
                    }
                }

                $Journal.Status = 'RolledBack'

                Write-Host 'EXECUTABLE ROLLBACK SUCCESSFUL'
            }
            catch {
                $Journal.Status = 'RecoveryRequired'

                $Journal | ConvertTo-Json |
                    Set-Content -LiteralPath $JournalPath -Encoding UTF8

                throw 'Executable replacement and rollback failed. Recovery required.'
            }
        }
        else {
            $Journal.Status = 'FailedBeforeReplacement'
        }

        $Journal | ConvertTo-Json |
            Set-Content -LiteralPath $JournalPath -Encoding UTF8

        throw $Failure
    }
}
finally {
    $Lock.Dispose()
}