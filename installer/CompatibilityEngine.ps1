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

$GameRoot = [IO.Path]::GetFullPath($GameRoot)

$JapaneseExe = 'FCC4FC39C862F84586E4E185EE485A69B0487B7C9578D0CEFDD548EDE7B3891D'
$EnglishExe = 'F8137EA2FDA08B9DCAFC47679D4E12C223032744115DBF7D7DD728F240371C6D'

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

Assert-Safe $GameRoot

$Exe = Join-Path $GameRoot 'ginei.exe'
$StateRoot = Join-Path $GameRoot '.LotGH-English-Translation'
$ArchiveRecord = Join-Path $StateRoot 'current-install.json'

foreach ($Path in @($Exe,$ArchiveRecord)) {
    Assert-Safe $Path
}

$ExeHash = ''
$ExecutableStatus = 'Missing'
$ExecutableBackupVerified = $false
$ExecutableRecoveryAvailable = $false

if (Test-Path -LiteralPath $Exe) {
    if (!(Test-Path -LiteralPath $Exe -PathType Leaf)) {
        throw 'Executable target is not a file.'
    }

    $ExeHash = (Get-FileHash -LiteralPath $Exe).Hash

    $ExecutableStatus = if ($ExeHash -eq $JapaneseExe) {
        'Japanese'
    }
    elseif ($ExeHash -eq $EnglishExe) {
        'English'
    }
    else {
        'Unknown'
    }
}

$ExecutableCompatible = ($ExecutableStatus -in @('Japanese','English'))

if (!$ExecutableCompatible) {
    throw 'Original Japanese game executable is missing or modified.'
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
    Where-Object Count -gt 1).Count -ne 0) {
    throw 'Duplicate manifest paths.'
}

$Results = @(
    foreach ($Row in $Manifest) {

        if ($Row.RelativePath -notmatch
            '^data\\[A-Za-z0-9_\\-]+\.(arc|mvx)$') {
            throw 'Unsafe manifest path.'
        }

        $File = Join-Path $GameRoot $Row.RelativePath
        Assert-Safe $File
        $Hash = ''

        if (!(Test-Path -LiteralPath $File -PathType Leaf)) {
            $Status = 'Missing'
        }
        else {
            $Hash = (Get-FileHash -LiteralPath $File).Hash

            $Status = if ($Hash -eq $Row.OriginalSHA256) {
                'Japanese'
            }
            elseif ($Hash -eq $Row.FinalSHA256) {
                'English'
            }
            else {
                'Unknown'
            }
        }

        [pscustomobject]@{
            RelativePath = $Row.RelativePath
            Status = $Status
            SHA256 = $Hash
        }
    }
)

$Japanese = @(
    $Results | Where-Object Status -eq 'Japanese'
).Count

$English = @(
    $Results | Where-Object Status -eq 'English'
).Count

$Missing = @(
    $Results | Where-Object Status -eq 'Missing'
).Count

$Unknown = @(
    $Results | Where-Object Status -eq 'Unknown'
).Count

$StatePath = Join-Path $GameRoot `
    '.LotGH-English-Translation\current-install.json'

$Managed = Test-Path -LiteralPath $StatePath -PathType Leaf

$Classification = if ($Managed) {
    'ManagedStateRequiresValidation'
}
elseif (
    $Japanese -eq $Manifest.Count -and
    $ExecutableStatus -eq 'Japanese'
) {
    'CleanJapanese'
}
elseif ($English -eq $Manifest.Count) {
    'UnmanagedEnglish'
}
else {
    'UnsupportedOrMixed'
}

[pscustomobject]@{
    GameRoot = $GameRoot
    ExecutableSHA256 = $ExeHash
    ExecutableCompatible = $ExecutableCompatible
    ExecutableStatus = $ExecutableStatus
    ExecutableBackupVerified = $ExecutableBackupVerified
    ExecutableRecoveryAvailable = $ExecutableRecoveryAvailable
    JapaneseFiles = $Japanese
    EnglishFiles = $English
    MissingFiles = $Missing
    UnknownFiles = $Unknown
    ManagedInstallation = $Managed
    Classification = $Classification
    Files = $Results
}
