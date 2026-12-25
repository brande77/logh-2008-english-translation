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

$GameRoot = [IO.Path]::GetFullPath($GameRoot).TrimEnd('\')
$PackageRoot = [IO.Path]::GetFullPath($PackageRoot)

function Assert-SafePath {
    param([string]$Path)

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

Assert-SafePath $GameRoot

$StateRoot = Join-Path $GameRoot '.LotGH-English-Translation'

foreach ($Relative in @(
    'current-install.json',
    'runtime\runtime-state.json'
)) {
    $Path = Join-Path $StateRoot $Relative
    Assert-SafePath $Path

    if (Test-Path -LiteralPath $Path) {
        throw 'Existing translation or runtime state detected.'
    }
}

$Manifest = @(
    Import-Csv -LiteralPath (
        Join-Path $PackageRoot `
            'manifests\game-version-baselines.csv'
    )
)

if ($Manifest.Count -ne 1075) {
    throw 'Invalid game version manifest.'
}

if (@($Manifest | Group-Object RelativePath |
    Where-Object Count -gt 1).Count -ne 0) {
    throw 'Duplicate version manifest paths.'
}

$RetailMatches = 0
$UpdatedMatches = 0
$Missing = 0
$Unknown = 0

$Problems = @()

foreach ($Row in $Manifest) {
    if (
        [IO.Path]::IsPathRooted($Row.RelativePath) -or
        $Row.RelativePath -match '(^|[\\/])\.\.([\\/]|$)' -or
        $Row.RelativePath -match ':'
    ) {
        throw 'Unsafe version manifest path.'
    }

    $Path = [IO.Path]::GetFullPath(
        (Join-Path $GameRoot $Row.RelativePath)
    )

    if (!$Path.StartsWith(
        "$GameRoot\",
        [StringComparison]::OrdinalIgnoreCase
    )) {
        throw 'Version manifest path escapes game directory.'
    }

    Assert-SafePath $Path

    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) {
        $Missing++
        $Problems += "MISSING: $($Row.RelativePath)"
        continue
    }

    $Hash = (Get-FileHash -LiteralPath $Path).Hash

    $IsRetail = $Hash -eq $Row.RetailSHA256
    $IsUpdated = $Hash -eq $Row.UpdatedSHA256

    if ($IsRetail) {
        $RetailMatches++
    }

    if ($IsUpdated) {
        $UpdatedMatches++
    }

    if (!$IsRetail -and !$IsUpdated) {
        $Unknown++
        $Problems += "UNKNOWN: $($Row.RelativePath)"
    }
}

$Classification = if ($Missing -gt 0) {
    'IncompleteInstallation'
}
elseif ($UpdatedMatches -eq $Manifest.Count) {
    'CleanJapanese101'
}
elseif ($RetailMatches -eq $Manifest.Count) {
    'CleanRetail100'
}
else {
    'UnsupportedOrMixed'
}

[pscustomobject]@{
    GameRoot = $GameRoot
    Classification = $Classification
    RequiredFiles = $Manifest.Count
    RetailMatches = $RetailMatches
    UpdatedMatches = $UpdatedMatches
    MissingFiles = $Missing
    UnknownFiles = $Unknown
    UpdateRequired = (
        $Classification -eq 'CleanRetail100'
    )
    TranslationAllowed = (
        $Classification -eq 'CleanJapanese101'
    )
    Problems = $Problems
}
