param(
    [Parameter(Mandatory)]
    [string]$PackageRoot,

    [Parameter(Mandatory)]
    [string]$GameRoot,

    [ValidateSet('Verify','Update')]
    [string]$Action = 'Verify'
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
$Exe = Join-Path $GameRoot 'ginei.exe'

$Updater = Join-Path $PackageRoot `
    'dependencies\official-update\ginei_update.exe'

$ExpectedUpdater = '443EB384780815B0A15DC8C444FA66F6F1611A66B7AEC6E6335A302632ECC95F'

$ExpectedExe = 'FCC4FC39C862F84586E4E185EE485A69B0487B7C9578D0CEFDD548EDE7B3891D'

if (!(Test-Path -LiteralPath $Exe -PathType Leaf)) {
    throw 'Existing Japanese game installation not found.'
}

if (!(Test-Path -LiteralPath $Updater -PathType Leaf)) {
    throw 'Bundled official updater is missing.'
}

if ((Get-FileHash -LiteralPath $Updater).Hash -ne $ExpectedUpdater) {
    throw 'Official updater integrity verification failed.'
}

Write-Host 'Official updater integrity: PASS'

if ($Action -eq 'Update') {

    if (Get-Process -Name 'ginei' -ErrorAction SilentlyContinue) {
        throw 'Close the game before running the updater.'
    }

    $StatePath = Join-Path $GameRoot `
        '.LotGH-English-Translation\current-install.json'

    if (Test-Path -LiteralPath $StatePath) {
        throw 'Existing translation state detected. Update operation blocked.'
    }

    $Manifest = @(Import-Csv -LiteralPath (
        Join-Path $PackageRoot 'manifests\binary-patches.csv'
    ))

    foreach ($Row in $Manifest) {
        if ($Row.RelativePath -notmatch
            '^data\\[A-Za-z0-9_\\-]+\.(arc|mvx)$') {
            throw 'Unsafe manifest path.'
        }

        $Target = Join-Path $GameRoot $Row.RelativePath

        if (Test-Path -LiteralPath $Target -PathType Leaf) {
            if ((Get-FileHash -LiteralPath $Target).Hash `
                -eq $Row.FinalSHA256) {
                throw 'Existing English translation detected. Update blocked.'
            }
        }
    }

    Write-Host 'Launching official 1.0.1 updater.'
    Write-Host 'Complete the official update wizard before continuing.'

    $Process = Start-Process `
        -FilePath $Updater `
        -WorkingDirectory (Split-Path $Updater -Parent) `
        -Wait `
        -PassThru

    Write-Host "Official updater exit code: $($Process.ExitCode)"

    if ($Process.ExitCode -ne 0) {
        throw 'Official updater did not report successful completion.'
    }
}
else {
    Write-Host 'Verification-only mode. Updater not executed.'
}

$ActualExe = (Get-FileHash -LiteralPath $Exe).Hash

if ($ActualExe -ne $ExpectedExe) {
    throw 'Original version 1.0.1 executable verification failed.'
}

Write-Host 'Original 1.0.1 executable: PASS'

$Compatibility = & (
    Join-Path $PackageRoot 'installer\CompatibilityEngine.ps1'
) -PackageRoot $PackageRoot -GameRoot $GameRoot

Write-Host "Japanese archives: $($Compatibility.JapaneseFiles)"
Write-Host "English archives: $($Compatibility.EnglishFiles)"
Write-Host "Unknown archives: $($Compatibility.UnknownFiles)"
Write-Host "Missing archives: $($Compatibility.MissingFiles)"
Write-Host "Classification: $($Compatibility.Classification)"

if ($Action -eq 'Update' -and
    $Compatibility.Classification -ne 'CleanJapanese') {
    throw 'Updated game does not match the supported Japanese baseline.'
}

$Compatibility
