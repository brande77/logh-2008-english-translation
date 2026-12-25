param(
    [Parameter(Mandatory)]
    [string]$PackageRoot,

    [Parameter(Mandatory)]
    [string]$GameRoot,

    [ValidateSet('Plan','Install')]
    [string]$Action = 'Plan',

    [ValidateSet('Offline')]
    [string]$Mode = 'Offline'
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

$Prerequisite = Join-Path $PackageRoot `
    'installer\PrerequisiteEngine.ps1'

$Controller = Join-Path $PackageRoot `
    'installer\InstallerController.ps1'

$Updater = Join-Path $PackageRoot `
    'dependencies\official-update\ginei_update.exe'

$ExpectedUpdater = '443EB384780815B0A15DC8C444FA66F6F1611A66B7AEC6E6335A302632ECC95F'

function Assert-GameClosed {
    if (Get-Process -Name 'ginei','GinLauncher' `
        -ErrorAction SilentlyContinue) {
        throw 'Close the game and launcher before continuing.'
    }
}

function Assert-RegisteredTarget {
    param([string]$ExpectedVersion)

    $Product = '{31727D77-90B4-49A4-B125-925B0F2F407E}'

    $RegistryPaths = @(
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\InstallShield_$Product",
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\InstallShield_$Product"
    )

    $Found = $false

    foreach ($Key in $RegistryPaths) {
        if (!(Test-Path -LiteralPath $Key)) {
            continue
        }

        $Entry = Get-ItemProperty -LiteralPath $Key

        if (!$Entry.InstallLocation) {
            throw 'Registered installation location is missing.'
        }

        $RegisteredPath = [IO.Path]::GetFullPath(
            $Entry.InstallLocation
        ).TrimEnd('\')

        if ($RegisteredPath -ne $GameRoot) {
            throw 'Registered game directory differs from selected directory.'
        }

        if ($Entry.DisplayVersion -ne $ExpectedVersion) {
            throw 'Registered game version does not match expected version.'
        }

        $Found = $true
    }

    if (!$Found) {
        throw 'Registered Japanese installation not found.'
    }
}

foreach ($File in @(
    $Prerequisite,
    $Controller,
    $Updater
)) {
    if (!(Test-Path -LiteralPath $File -PathType Leaf)) {
        throw "Missing installation component: $File"
    }
}

if ((Get-FileHash -LiteralPath $Updater).Hash `
    -ne $ExpectedUpdater) {
    throw 'Official updater integrity verification failed.'
}

$Result = & $Prerequisite `
    -PackageRoot $PackageRoot `
    -GameRoot $GameRoot

if ($Result.Classification -notin @(
    'CleanRetail100',
    'CleanJapanese101'
)) {
    throw "Unsupported installation: $($Result.Classification)"
}

if ($Action -eq 'Plan') {
    return [pscustomobject]@{
        GameRoot = $GameRoot
        Classification = $Result.Classification
        UpdateRequired = $Result.UpdateRequired
        TranslationAllowedNow = $Result.TranslationAllowed
        OfficialUpdaterVerified = $true
        OfficialUpdaterExecuted = $false
        TranslationExecuted = $false
        SelectedMode = $Mode
    }
}

Assert-GameClosed

# Authorized development execution target.
$AllowedGame = 'C:\LotGH-English-Translation\working\offline-graphical-installer-candidate\Game'

if ($GameRoot -ne $AllowedGame) {
    throw 'Execution is restricted to the registered development game.'
}

Assert-GameClosed

$UpdateExecuted = $false

if ($Result.UpdateRequired) {

    Assert-RegisteredTarget '1.00.0000'

    foreach ($Name in @('xlive.dll','xlive.ini')) {
        if (Test-Path -LiteralPath (
            Join-Path $GameRoot $Name
        )) {
            throw "Unexpected runtime file before update: $Name"
        }
    }

    $Signature = Get-AuthenticodeSignature `
        -LiteralPath $Updater

    if ($Signature.Status -ne 'Valid') {
        throw 'Official updater signature verification failed.'
    }

    Write-Host 'OFFICIAL VERSION 1.0.1 UPDATE REQUIRED'
        Write-Host 'Complete the official Japanese updater wizard.'

    $UpdaterProcess = Start-Process `
        -FilePath $Updater `
        -WorkingDirectory (Split-Path $Updater -Parent) `
        -PassThru

    if (!$UpdaterProcess) {
        throw 'Could not start the official Japanese updater.'
    }

    Write-Host "Official updater PID: $($UpdaterProcess.Id)"
    Write-Host 'Monitoring updater and game processes concurrently.'

    $DetectionDeadline = (Get-Date).AddMinutes(15)
    $PostExitDeadline = $null
    $GameDetected = $false

    while ((Get-Date) -lt $DetectionDeadline) {

        $GameProcesses = @(
            Get-Process -Name 'ginei','GinLauncher' `
                -ErrorAction SilentlyContinue
        )

        if ($GameProcesses.Count -gt 0) {
            $GameDetected = $true
            break
        }

        $UpdaterProcess.Refresh()

        if ($UpdaterProcess.HasExited) {

            if ($null -eq $PostExitDeadline) {
                $PostExitDeadline = (Get-Date).AddSeconds(20)
                Write-Host 'Updater process exited. Allowing game launch to settle.'
            }

            if ((Get-Date) -ge $PostExitDeadline) {
                break
            }
        }

        Start-Sleep -Seconds 1
    }

    if (!$GameDetected) {

        $UpdaterProcess.Refresh()

        if (!$UpdaterProcess.HasExited) {
            throw 'Updater did not complete or launch the game within the allowed time.'
        }

        Write-Host 'No automatically launched game detected.'
    }
    else {

        Write-Host "Detected game processes: $($GameProcesses.Count)"

        Add-Type -AssemblyName System.Windows.Forms

        [System.Windows.Forms.MessageBox]::Show(
            "The official Japanese update has completed its game-launch stage.`r`n`r`nThe game may have started automatically.`r`n`r`nPlease close the Japanese game normally, including its launcher.`r`n`r`nClick OK after closing the game. The English translation installation will then continue automatically.",
            'Legend of the Galactic Heroes - Continue Installation',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null

        Write-Host 'Confirmation received.'
        Write-Host 'Verifying game and launcher shutdown.'

        $ClosureDeadline = (Get-Date).AddMinutes(15)

        while ((Get-Date) -lt $ClosureDeadline) {

            $Remaining = @(
                Get-Process -Name 'ginei','GinLauncher' `
                    -ErrorAction SilentlyContinue
            )

            if ($Remaining.Count -eq 0) {
                break
            }

            Start-Sleep -Seconds 2
        }

        $Remaining = @(
            Get-Process -Name 'ginei','GinLauncher' `
                -ErrorAction SilentlyContinue
        )

        if ($Remaining.Count -gt 0) {
            throw 'Game or launcher remains open. Installation stopped safely.'
        }
    }

    Write-Host 'GAME AND LAUNCHER CLOSED SUCCESSFULLY'

    Write-Host 'Waiting for official updater process to finish.'

    if (!$UpdaterProcess.WaitForExit(900000)) {
        throw 'Official updater did not exit within 15 minutes.'
    }

    $UpdaterProcess.Refresh()

    Write-Host "Official updater exit code: $($UpdaterProcess.ExitCode)"

    if ($UpdaterProcess.ExitCode -ne 0) {
        throw 'Official updater did not complete successfully.'
    }

    $UpdateExecuted = $true
    Write-Host 'GAME AND LAUNCHER CLOSED SUCCESSFULLY'
Write-Host 'GAME AND LAUNCHER CLOSED SUCCESSFULLY'
Write-Host 'CONTINUING WITH JAPANESE VERSION VERIFICATION'

Assert-RegisteredTarget '1.01.0000'

    $Result = & $Prerequisite `
        -PackageRoot $PackageRoot `
        -GameRoot $GameRoot

    if (
        $Result.Classification -ne 'CleanJapanese101' -or
        !$Result.TranslationAllowed
    ) {
        throw 'Official update verification failed. Translation blocked.'
    }

    Write-Host 'OFFICIAL VERSION 1.0.1 UPDATE VERIFIED'
}
else {
    Assert-RegisteredTarget '1.01.0000'

    Write-Host 'OFFICIAL VERSION 1.0.1 ALREADY VERIFIED'
    Write-Host 'Redundant official update skipped.'
}

Assert-GameClosed

if (
    $Result.Classification -ne 'CleanJapanese101' -or
    !$Result.TranslationAllowed
) {
    throw 'Mandatory version prerequisite not satisfied.'
}

Write-Host 'MANDATORY GAME VERSION PREREQUISITE: PASS'

# Preserve the tested archive and runtime controller.
& $Controller `
    -Action Install `
    -Mode $Mode `
    -PackageRoot $PackageRoot `
    -GameRoot $GameRoot

Write-Host 'INSTALLATION WORKFLOW SUCCESSFUL'

[pscustomobject]@{
    GameRoot = $GameRoot
    RequiredVersion = '1.0.1'
    OfficialUpdaterExecuted = $UpdateExecuted
    VersionPrerequisiteVerified = $true
    TranslationControllerCompleted = $true
    SelectedMode = $Mode
}

