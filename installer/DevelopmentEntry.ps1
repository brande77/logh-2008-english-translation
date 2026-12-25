param(
    [Parameter(Mandatory)]
    [ValidateSet('Install','Switch','Repair','Uninstall','Recover')]
    [string]$Action,

    [Parameter(Mandatory)]
    [string]$GameRoot,

    [Parameter(Mandatory)]
    [string]$PackageRoot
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

$AllowedGame = 'C:\Program Files (x86)\BANDAI NAMCO GAMES\Ginei'

$GameRoot = [IO.Path]::GetFullPath($GameRoot).TrimEnd('\')
$PackageRoot = [IO.Path]::GetFullPath($PackageRoot)

$LogDir = 'C:\LotGH-English-Translation\working\diagnostics\R172RELEASE-40S\operations'

New-Item -ItemType Directory -Path $LogDir -Force |
    Out-Null

$Log = Join-Path $LogDir (
    'installer-operation-' +
    (Get-Date -Format 'yyyyMMdd-HHmmss-fff') +
    '.txt'
)

$ExitCode = 1

Start-Transcript -Path $Log -Force | Out-Null

try {
    Write-Host 'INITIALIZING WINDOWS POWERSHELL BACKEND'
    Write-Host "PowerShell version: $($PSVersionTable.PSVersion)"
    Write-Host "PSHOME: $PSHOME"
    Write-Host "64-bit process: $([Environment]::Is64BitProcess)"

    $ModuleRoot = Join-Path $PSHOME 'Modules'

    if (!(Test-Path -LiteralPath $ModuleRoot -PathType Container)) {
        throw 'Built-in PowerShell module directory missing.'
    }

    $env:PSModulePath = $ModuleRoot

    foreach ($Name in @(
        'Microsoft.PowerShell.Management',
        'Microsoft.PowerShell.Utility',
        'Microsoft.PowerShell.Security'
    )) {
        $Module = Join-Path $ModuleRoot "$Name\$Name.psd1"

        if (!(Test-Path -LiteralPath $Module -PathType Leaf)) {
            throw "Required PowerShell module missing: $Name"
        }

        Import-Module -Name $Module -Force -ErrorAction Stop

        Write-Host "MODULE INITIALIZED: $Name"
    }

    foreach ($Name in @(
        'Get-FileHash',
        'Import-Csv',
        'ConvertFrom-Json',
        'ConvertTo-Json',
        'Get-AuthenticodeSignature',
        'Set-Clipboard'
    )) {
        Get-Command $Name -ErrorAction Stop | Out-Null
        Write-Host "COMMAND VERIFIED: $Name"
    }

    Write-Host 'POWERSHELL BACKEND INITIALIZATION SUCCESSFUL'

    if ($GameRoot -ne $AllowedGame) {
        throw 'Development installer is restricted to the registered C drive game.'
    }

    $Identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $Principal = New-Object Security.Principal.WindowsPrincipal($Identity)

    if (!$Principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )) {
        throw 'Administrator privileges are required.'
    }

    if (Get-Process -Name 'ginei','GinLauncher' `
        -ErrorAction SilentlyContinue) {
        throw 'Close the game and launcher before continuing.'
    }

    $RegistryKey = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\InstallShield_{31727D77-90B4-49A4-B125-925B0F2F407E}'

    $Registered = Get-ItemProperty -LiteralPath $RegistryKey

    if (!$Registered.InstallLocation) {
        throw 'Registered installation location missing.'
    }

    $RegisteredPath = [IO.Path]::GetFullPath(
        $Registered.InstallLocation
    ).TrimEnd('\')

    if ($RegisteredPath -ne $GameRoot) {
        throw 'Selected game does not match registered installation.'
    }

    if ($Action -eq 'Install') {

        $Workflow = Join-Path $PackageRoot `
            'installer\InstallationWorkflow.ps1'

        & $Workflow `
            -Action Install `
            -Mode Offline `
            -PackageRoot $PackageRoot `
            -GameRoot $GameRoot
    }
    else {
        $Controller = Join-Path $PackageRoot `
            'installer\InstallerController.ps1'

        & $Controller `
            -Action $Action `
            -Mode Offline `
            -PackageRoot $PackageRoot `
            -GameRoot $GameRoot
    }

    Write-Host "`nINSTALLER OPERATION SUCCESSFUL"
    $ExitCode = 0
}
catch {
    Write-Host "`nINSTALLER OPERATION FAILED"
    Write-Host $_.Exception.Message
    Write-Host "`nScript stack trace:"
    Write-Host $_.ScriptStackTrace
    Write-Host "`nError details:"
    Write-Host ($_ | Out-String)
    Write-Host "Diagnostic log: $Log"
}
finally {
    Stop-Transcript | Out-Null

    try {
        Get-Content -LiteralPath $Log -Raw | Set-Clipboard
    }
    catch {
        Write-Warning 'Clipboard unavailable.'
    }
}

exit $ExitCode

