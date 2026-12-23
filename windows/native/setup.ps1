# ----------------------------------------------------------------
# Recipe: PowerShell (pwsh) Modules, Emacs Daemon & Ollama
# ----------------------------------------------------------------
[CmdletBinding()]
param ()

$ErrorActionPreference = "Stop"

### ================================
### POWERSHELL MODULES AND POLICY
### ================================
Write-Host "[*] Instalando modulos PowerShell essenciais..." -ForegroundColor Cyan

$Modules = @("PSWindowsUpdate", "Terminal-Icons", "NerdFonts", "Fonts", "pstools")
foreach ($Module in $Modules) {
	if (-not (Get-Module -ListAvailable -Name $Module)) {
		Install-Module -Name $Module -Force -SkipPublisherCheck -Scope CurrentUser -ErrorAction SilentlyContinue
	}
}

if ((Get-ExecutionPolicy -Scope CurrentUser) -ne "RemoteSigned") {
	Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force -ErrorAction SilentlyContinue
}

### ================================
### WINNAT IANA DYNAMIC PORTS
### ================================
$IanaStartPort = 49152
$DynamicPorts  = netsh int ipv4 show dynamicport tcp

if ($DynamicPorts -notmatch $IanaStartPort) {
	Write-Host "[*] Ajustando faixa dinamica do WinNAT para o padrao IANA..." -ForegroundColor Cyan
	$Commands = @(
		"net stop winnat",
		"netsh int ipv4 set dynamicport tcp start=$IanaStartPort num=16384",
		"netsh int ipv6 set dynamicport tcp start=$IanaStartPort num=16384",
		"net start winnat"
	) -join " && "
	sudo cmd /c $Commands
}

### ================================
### HYPER-V ADMINISTRATORS GROUP
### ================================
$HvGroup = Get-LocalGroup -SID "S-1-5-32-578" -ErrorAction SilentlyContinue
if ($HvGroup) {
	$IsHvMember = Get-LocalGroupMember -SID "S-1-5-32-578" -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "*\$env:USERNAME" -or $_.Name -eq $env:USERNAME }
	if (-not $IsHvMember) {
		Write-Host "[*] Adicionando '$env:USERNAME' ao grupo '$($HvGroup.Name)'..." -ForegroundColor Cyan
		sudo pwsh -NoProfile -Command "Add-LocalGroupMember -SID 'S-1-5-32-578' -Member '$env:USERNAME'"
	}
}

### ================================
### SHORTCUT HELPERS
### ================================
$WshShell      = New-Object -ComObject WScript.Shell
$UserHome      = $env:USERPROFILE
$AppData       = $env:APPDATA
$LocalAppData  = $env:LOCALAPPDATA
$StartupFolder = [Environment]::GetFolderPath("Startup")
$CustomFolder  = Join-Path $AppData "Microsoft\Windows\Start Menu\Programs\Custom"

function New-AppShortcut {
	param (
		[Parameter(Mandatory)] [string] $TargetPath,
		[Parameter(Mandatory)] [string] $ShortcutPath,
		[string] $Arguments = "",
		[string] $Description = "",
		[string] $WorkingDirectory = "",
		[string] $IconLocation = ""
	)
	$Folder = Split-Path -Path $ShortcutPath -Parent
	if (-not (Test-Path -Path $Folder)) {
		New-Item -ItemType Directory -Path $Folder -Force | Out-Null
	}
	$Shortcut = $WshShell.CreateShortcut($ShortcutPath)
	$Shortcut.TargetPath = $TargetPath
	if ($Arguments)        { $Shortcut.Arguments = $Arguments }
	if ($Description)      { $Shortcut.Description = $Description }
	if ($WorkingDirectory) { $Shortcut.WorkingDirectory = $WorkingDirectory }
	if ($IconLocation)     { $Shortcut.IconLocation = $IconLocation }
	$Shortcut.Save()
}

### ================================
### EMACS DAEMON SHORTCUTS & ASSOC
### ================================
& (Join-Path $PSScriptRoot "emacs.ps1")

### ================================
### OLLAMA SHORTCUTS
### ================================
Write-Host "[*] Verificando instalacao do Ollama e gerando atalhos..." -ForegroundColor Cyan

$OllamaAppPath      = Join-Path $LocalAppData "Programs\Ollama\ollama app.exe"
$OllamaIconPath     = Join-Path $LocalAppData "Programs\Ollama\app.ico"
$TargetFolderOllama = Join-Path $CustomFolder "Ollama"

if (Test-Path $OllamaAppPath) {
	New-AppShortcut -TargetPath $OllamaAppPath -ShortcutPath "$StartupFolder\Ollama.lnk" `
		-Description "Inicia o Ollama no boot" -IconLocation $OllamaIconPath
	New-AppShortcut -TargetPath $OllamaAppPath -ShortcutPath "$TargetFolderOllama\Ollama.lnk" `
		-Description "Inicia o Ollama" -IconLocation $OllamaIconPath
} else {
	Write-Warning "Ollama nao foi encontrado em '$OllamaAppPath'. Atalhos ignorados."
}

### ================================
### CANONICAL PATH & MSYS2 SHIMS
### ================================
Write-Host "[*] Normalizando ordem por prioridade do PATH do usuario (MSYS2 -> Runtimes -> Apps -> Shims -> WindowsApps)..." -ForegroundColor Cyan

function Get-PathPriority {
	param([string]$Entry, [string]$MsysBase)
	$Exp = [Environment]::ExpandEnvironmentVariables($Entry).TrimEnd('\')
	$Low = $Exp.ToLowerInvariant()
	$Base = $MsysBase.TrimEnd('\').ToLowerInvariant()
	if ($Low -eq "$Base\ucrt64\bin")    { return 0 }
	if ($Low -eq "$Base\usr\local\bin") { return 1 }
	if ($Low -eq "$Base\usr\bin")       { return 2 }
	if ($Low -eq $Base -or $Low.StartsWith("$Base\")) { return 3 }
	if ($Low -like '*\microsoft\windowsapps*') { return 50 }
	if ($Low -like '*\winget\links*')          { return 40 }
	if ($Low -like '*\winget\packages*')       { return 41 }
	if ($Low -like '*\programs\python*')       { return 10 }
	if ($Low -like '*\go\bin' -or $Low -like '*\.dotnet\tools' -or $Low -like '*\.cargo\bin' -or
		$Low -like '*\coursier\*' -or $Low -like '*\programs\nu\*') { return 11 }
	if ($Low -like '*\scoop\apps*' -or $Low -like '*\scoop\shims*') { return 12 }
	if ($Low -like '*\appdata\local\programs\*' -or $Low -like '*\githubdesktop\*' -or
		$Low -like '*\unity\bin' -or $Low -like '*\powertoys\*') { return 20 }
	if ($Low -like '*\program files (x86)\*' -or $Low -like '*\program files (x86)') { return 22 }
	if ($Low -like '*\program files\*' -or $Low -like '*\program files')             { return 21 }
	return 30
}

$MsysRoot = if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { 'C:\msys64' }
$RegUser = 'HKCU:\Environment'
$RawUserPath = (Get-Item -LiteralPath $RegUser).GetValue('Path', '', 'DoNotExpandEnvironmentNames')
if (-not [string]::IsNullOrWhiteSpace($RawUserPath)) {
	$ProgramFilesDir = [Environment]::GetFolderPath('ProgramFiles')
	$CanonicalPrefix = @(
		(Join-Path $MsysRoot 'ucrt64\bin'),
		(Join-Path $MsysRoot 'usr\local\bin'),
		(Join-Path $MsysRoot 'usr\bin')
	) | Where-Object { Test-Path -LiteralPath $_ }
	$CanonicalExtra = @(
		(Join-Path $ProgramFilesDir 'qemu')
	) | Where-Object { Test-Path -LiteralPath $_ }
	$UserParts = $RawUserPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
	$Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
	$Ranked = [System.Collections.Generic.List[pscustomobject]]::new()
	$Idx = 0

	foreach ($Entry in @($CanonicalPrefix + $UserParts + $CanonicalExtra)) {
		$Norm = [Environment]::ExpandEnvironmentVariables($Entry).TrimEnd('\')
		if ($Seen.Add($Norm)) {
			$Ranked.Add([pscustomobject]@{
				Priority = Get-PathPriority -Entry $Entry -MsysBase $MsysRoot
				Index    = $Idx++
				Value    = $Entry
			})
		}
	}
	$NewUserPath = ($Ranked | Sort-Object -Property Priority, Index | ForEach-Object { $_.Value }) -join ';'
	if ($NewUserPath -ne $RawUserPath) {
		[Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Environment', 'Path', $NewUserPath, [Microsoft.Win32.RegistryValueKind]::ExpandString)
	}
}

$PrettierShim = Join-Path $MsysRoot 'ucrt64\bin\prettier'
$NodeExe = Join-Path $MsysRoot 'ucrt64\bin\node.exe'
if ((Test-Path -LiteralPath $PrettierShim) -and (Test-Path -LiteralPath $NodeExe)) {
	$ShimContent = Get-Content -LiteralPath $PrettierShim -Raw
	if ($ShimContent -match '\$basedir/node"') {
		$FixedShim = ($ShimContent -replace '\$basedir/node"', '$basedir/node.exe"') -replace "`r`n", "`n"
		[System.IO.File]::WriteAllText($PrettierShim, $FixedShim, [System.Text.UTF8Encoding]::new($false))
	}
}

### ================================
### DUAL-HOME XDG JUNCTIONS (MSYS2)
### ================================
function Sync-DualHomeJunctions {
	param([string]$MsysBase, [string]$UserBase)
	$MsysShare = Join-Path $MsysBase "home\$env:USERNAME\.local\share"
	$WinShare  = Join-Path $UserBase ".local\share"
	if (-not (Test-Path -LiteralPath $MsysShare)) { return }
	if (-not (Test-Path -LiteralPath $WinShare)) {
		New-Item -ItemType Directory -Path $WinShare -Force | Out-Null
	}
	foreach ($Repo in @("setup", "shell")) {
		$Src = Join-Path $MsysShare $Repo
		$Dst = Join-Path $WinShare $Repo
		if (-not (Test-Path -LiteralPath $Src)) { continue }
		if (Test-Path -LiteralPath $Dst) { continue }
		New-Item -ItemType Junction -Path $Dst -Target $Src | Out-Null
	}
}
Sync-DualHomeJunctions -MsysBase $MsysRoot -UserBase $env:USERPROFILE

Write-Host "[V] Configuracao PowerShell (pwsh) finalizada com sucesso!" -ForegroundColor Green
