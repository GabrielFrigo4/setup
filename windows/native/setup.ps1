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
	if (Get-Command sudo -ErrorAction SilentlyContinue) { sudo cmd /c $Commands } elseif (([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { cmd /c $Commands } else { Write-Warning "sudo nativo desabilitado e terminal nao elevado; pulei ajuste WinNAT." }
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
Write-Host "[*] Normalizando ordem do PATH do usuario (MSYS2 antes de Scoop/GnuWin32, sem sombrear nativos)..." -ForegroundColor Cyan

$RegUser = 'HKCU:\Environment'
$RawUserPath = (Get-Item -LiteralPath $RegUser).GetValue('Path', '', 'DoNotExpandEnvironmentNames')
if (-not [string]::IsNullOrWhiteSpace($RawUserPath)) {
	$MsysRoot = if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { 'C:\msys64' }
	$MsysRootNorm = $MsysRoot.TrimEnd('\')
	$MsysDirs = @(
		(Join-Path $MsysRoot 'ucrt64\bin'),
		(Join-Path $MsysRoot 'usr\local\bin'),
		(Join-Path $MsysRoot 'usr\bin')
	) | Where-Object { Test-Path -LiteralPath $_ }
	$MsysNormSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
	[void]$MsysNormSet.Add($MsysRootNorm)
	foreach ($Dir in $MsysDirs) {
		[void]$MsysNormSet.Add($Dir.TrimEnd('\'))
	}

	$UserParts = $RawUserPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
	$Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
	$Filtered = [System.Collections.Generic.List[string]]::new()
	foreach ($Part in $UserParts) {
		$Norm = [Environment]::ExpandEnvironmentVariables($Part).TrimEnd('\')
		if ($MsysNormSet.Contains($Norm)) { continue }
		if ($Seen.Add($Norm)) { $Filtered.Add($Part) }
	}

	$InsertIdx = $Filtered.Count
	for ($i = 0; $i -lt $Filtered.Count; $i++) {
		$Expanded = [Environment]::ExpandEnvironmentVariables($Filtered[$i])
		if ($Expanded -match '(?i)(^|\\)(scoop\\shims|GnuWin32)(\\|$)') {
			$InsertIdx = $i
			break
		}
	}

	$Clean = [System.Collections.Generic.List[string]]::new()
	for ($i = 0; $i -lt $InsertIdx; $i++) {
		$Clean.Add($Filtered[$i])
	}
	foreach ($Dir in $MsysDirs) {
		$Norm = $Dir.TrimEnd('\')
		if ($Seen.Add($Norm)) { $Clean.Add($Dir) }
	}
	for ($i = $InsertIdx; $i -lt $Filtered.Count; $i++) {
		$Clean.Add($Filtered[$i])
	}

	$NewUserPath = $Clean -join ';'
	if ($NewUserPath -ne $RawUserPath) {
		[Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Environment', 'Path', $NewUserPath, [Microsoft.Win32.RegistryValueKind]::ExpandString)
	}
}

$PrettierShim = Join-Path (if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { 'C:\msys64' }) 'ucrt64\bin\prettier'
$NodeExe = Join-Path (if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { 'C:\msys64' }) 'ucrt64\bin\node.exe'
if ((Test-Path -LiteralPath $PrettierShim) -and (Test-Path -LiteralPath $NodeExe)) {
	$ShimContent = Get-Content -LiteralPath $PrettierShim -Raw
	if ($ShimContent -match '\$basedir/node"') {
		$FixedShim = ($ShimContent -replace '\$basedir/node"', '$basedir/node.exe"') -replace "`r`n", "`n"
		[System.IO.File]::WriteAllText($PrettierShim, $FixedShim, [System.Text.UTF8Encoding]::new($false))
	}
}

Write-Host "[V] Configuracao PowerShell (pwsh) finalizada com sucesso!" -ForegroundColor Green
