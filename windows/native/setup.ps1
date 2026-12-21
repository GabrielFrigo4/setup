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
Write-Host "[*] Normalizando ordem do PATH do usuario (MSYS2 antes de Scoop/GnuWin32)..." -ForegroundColor Cyan

$RegUser = 'HKCU:\Environment'
$RawUserPath = (Get-Item -LiteralPath $RegUser).GetValue('Path', '', 'DoNotExpandEnvironmentNames')
if (-not [string]::IsNullOrWhiteSpace($RawUserPath)) {
	$MsysRoot = if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { 'C:\msys64' }
	$ProgramFilesDir = [Environment]::GetFolderPath('ProgramFiles')
	$CanonicalPrefix = @(
		(Join-Path $MsysRoot 'ucrt64\bin'),
		(Join-Path $MsysRoot 'usr\local\bin'),
		(Join-Path $MsysRoot 'usr\bin')
	) | Where-Object { Test-Path -LiteralPath $_ }
	$CanonicalSuffix = @(
		(Join-Path $ProgramFilesDir 'qemu')
	) | Where-Object { Test-Path -LiteralPath $_ }
	$UserParts = $RawUserPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
	$Seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
	$Clean = [System.Collections.Generic.List[string]]::new()

	foreach ($Dir in $CanonicalPrefix) {
		$Norm = $Dir.TrimEnd('\')
		if ($Seen.Add($Norm)) { $Clean.Add($Dir) }
	}
	foreach ($Part in $UserParts) {
		$Norm = [Environment]::ExpandEnvironmentVariables($Part).TrimEnd('\')
		if ($Seen.Add($Norm)) { $Clean.Add($Part) }
	}
	foreach ($Dir in $CanonicalSuffix) {
		$Norm = $Dir.TrimEnd('\')
		if ($Seen.Add($Norm)) { $Clean.Add($Dir) }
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
