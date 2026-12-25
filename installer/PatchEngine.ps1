param(
    [Parameter(Mandatory)]
    [string]$PackageRoot,

    [Parameter(Mandatory)]
    [string]$OriginalRoot,

    [Parameter(Mandatory)]
    [string]$OutputRoot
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

function Get-SHA256 {
    param([string]$Path)
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Resolve-SafePath {
    param(
        [string]$Base,
        [string]$Relative
    )

    if (
        [string]::IsNullOrWhiteSpace($Relative) -or
        [IO.Path]::IsPathRooted($Relative) -or
        $Relative -match '(^|[\\/])\.\.([\\/]|$)' -or
        $Relative.Contains(':')
    ) {
        throw "Unsafe relative path: $Relative"
    }

    $BaseFull = [IO.Path]::GetFullPath($Base).TrimEnd('\','/')
    $Full = [IO.Path]::GetFullPath(
        (Join-Path $BaseFull $Relative)
    )

    if (!$Full.StartsWith(
        "$BaseFull\",
        [StringComparison]::OrdinalIgnoreCase
    )) {
        throw "Path escapes its permitted directory: $Relative"
    }

    return $Full
}

$ManifestPath = Join-Path $PackageRoot 'manifests\binary-patches.csv'
$PatchRoot = Join-Path $PackageRoot 'payload\binary-patches'
$Runtime = Join-Path $PackageRoot 'dependencies\HDiffPatch\hpatchz.exe'

$ExpectedRuntime = '9703C694B5955C576D9F0E26E98B60941F0BBB53B382B1F1988D75D461E580CB'

if ((Get-SHA256 $Runtime) -ne $ExpectedRuntime) {
    throw 'Patch runtime integrity verification failed.'
}

$Manifest = @(Import-Csv -LiteralPath $ManifestPath)

if ($Manifest.Count -ne 47) {
    throw 'Invalid translation manifest count.'
}

if (@($Manifest | Group-Object RelativePath |
    Where-Object Count -gt 1).Count -ne 0) {
    throw 'Duplicate translation manifest entries.'
}

$OriginalFull = [IO.Path]::GetFullPath($OriginalRoot).TrimEnd('\')
$OutputFull = [IO.Path]::GetFullPath($OutputRoot).TrimEnd('\')

if (
    $OutputFull -eq $OriginalFull -or
    $OutputFull.StartsWith(
        "$OriginalFull\",
        [StringComparison]::OrdinalIgnoreCase
    ) -or
    $OriginalFull.StartsWith(
        "$OutputFull\",
        [StringComparison]::OrdinalIgnoreCase
    )
) {
    throw 'Source and output directories must be separate.'
}

if (Test-Path -LiteralPath $OutputRoot) {
    throw 'Output directory already exists.'
}

Write-Host 'Checking all original files and binary patches...'

$Plan = @(
    foreach ($Row in $Manifest) {
        if ($Row.RelativePath -notmatch '^data\\.+\.(arc|mvx)$') {
            throw "Unexpected game file: $($Row.RelativePath)"
        }

        if ($Row.PatchPath -ne "$($Row.RelativePath).hdiff") {
            throw 'Unexpected patch filename.'
        }

        foreach ($Hash in @(
            $Row.OriginalSHA256,
            $Row.FinalSHA256,
            $Row.PatchSHA256
        )) {
            if ($Hash -notmatch '^[A-Fa-f0-9]{64}$') {
                throw 'Invalid manifest SHA256.'
            }
        }

        $Original = Resolve-SafePath $OriginalRoot $Row.RelativePath
        $Delta = Resolve-SafePath $PatchRoot $Row.PatchPath
        $Output = Resolve-SafePath $OutputRoot $Row.RelativePath

        if ((Get-SHA256 $Original) -ne $Row.OriginalSHA256) {
            throw "Unsupported original file: $($Row.RelativePath)"
        }

        if ((Get-SHA256 $Delta) -ne $Row.PatchSHA256) {
            throw "Damaged binary patch: $($Row.PatchPath)"
        }

        [PSCustomObject]@{
            RelativePath = $Row.RelativePath
            Original = $Original
            Delta = $Delta
            Output = $Output
            FinalSHA256 = $Row.FinalSHA256
            FinalBytes = [long]$Row.FinalBytes
        }
    }
)

Write-Host 'All source files and patches verified.'

New-Item -ItemType Directory -Path $OutputRoot | Out-Null

$Index = 0

foreach ($Item in $Plan) {
    $Index++

    New-Item -ItemType Directory `
        -Path (Split-Path $Item.Output -Parent) `
        -Force | Out-Null

    $Result = & $Runtime `
        $Item.Original `
        $Item.Delta `
        $Item.Output 2>&1

    $Code = $LASTEXITCODE

    if ($Code -ne 0) {
        $Result | ForEach-Object { Write-Host "$_" }
        throw "Patch application failed: $($Item.RelativePath)"
    }

    if ((Get-SHA256 $Item.Output) -ne $Item.FinalSHA256) {
        throw "Reconstructed file hash mismatch: $($Item.RelativePath)"
    }

    if ((Get-Item -LiteralPath $Item.Output).Length -ne $Item.FinalBytes) {
        throw "Reconstructed file size mismatch: $($Item.RelativePath)"
    }

    Write-Host "[$Index/$($Plan.Count)] PASS: $($Item.RelativePath)"
}

Write-Host 'PATCH ENGINE COMPLETED SUCCESSFULLY'
Write-Host "Verified translated files: $Index"
