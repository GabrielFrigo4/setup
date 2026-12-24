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

function _Invoke-ElevatedCommand([string]$FilePath, [string]$Arguments) {
	if (Get-Command sudo -ErrorAction SilentlyContinue) {
		& sudo $FilePath $Arguments
		if ($LASTEXITCODE -ne 0) { Write-Warning "Comando elevado retornou código $LASTEXITCODE." }
		return
	}
	try {
		$p = Start-Process -FilePath $FilePath -ArgumentList $Arguments -Verb RunAs -Wait -PassThru -ErrorAction Stop
		if ($p -and $p.ExitCode -ne 0) { Write-Warning "Comando elevado retornou código $($p.ExitCode)." }
	} catch {
		Write-Warning "Elevação UAC cancelada ou falhou: $($_.Exception.Message)"
	}
}

### ================================
### WINNAT IANA DYNAMIC PORTS
### ================================
$IanaStartPort = 49152
$DynamicPorts  = (netsh int ipv4 show dynamicport tcp) -join "`n"

if ($DynamicPorts -notmatch "(?im)(?:start port|porta inicial)\s*:\s*$IanaStartPort\b") {
	Write-Host "[*] Ajustando faixa dinamica do WinNAT para o padrao IANA..." -ForegroundColor Cyan
	$WinNatScript = @(
		"`$ErrorActionPreference = 'Stop'",
		"`$stopped = `$false",
		"try {",
		"	net stop winnat",
		"	if (`$LASTEXITCODE -ne 0) { throw 'Falha ao parar servico winnat.' }",
		"	`$stopped = `$true",
		"	netsh int ipv4 set dynamicport tcp start=$IanaStartPort num=16384",
		"	if (`$LASTEXITCODE -ne 0) { throw 'Falha ao ajustar porta dinamica IPv4.' }",
		"	netsh int ipv6 set dynamicport tcp start=$IanaStartPort num=16384",
		"	if (`$LASTEXITCODE -ne 0) { throw 'Falha ao ajustar porta dinamica IPv6.' }",
		"} catch {",
		"	Write-Warning ('Falha ao ajustar WinNAT: ' + `$_.Exception.Message)",
		"} finally {",
		"	if (`$stopped) {",
		"		net start winnat",
		"		if (`$LASTEXITCODE -ne 0) { Write-Warning 'Falha ao reiniciar servico winnat.' }",
		"	}",
		"}"
	) -join "; "
	_Invoke-ElevatedCommand "pwsh.exe" "-NoProfile -Command `"$WinNatScript`""
}

### ================================
### HYPER-V ADMINISTRATORS GROUP
### ================================
$HvGroup = Get-LocalGroup -SID "S-1-5-32-578" -ErrorAction SilentlyContinue
if ($HvGroup) {
	$CurrentUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name
	$IsHvMember = Get-LocalGroupMember -SID "S-1-5-32-578" -ErrorAction SilentlyContinue | Where-Object { $_.Name -ieq $CurrentUser -or $_.Name -like "*\$env:USERNAME" -or $_.Name -eq $env:USERNAME }
	if (-not $IsHvMember) {
		Write-Host "[*] Adicionando '$CurrentUser' ao grupo '$($HvGroup.Name)'..." -ForegroundColor Cyan
		_Invoke-ElevatedCommand "pwsh.exe" "-NoProfile -Command `"Add-LocalGroupMember -SID 'S-1-5-32-578' -Member '$CurrentUser'`""
		Write-Warning "Faca logoff/logon (ou reinicie) para atualizar o token do grupo '$($HvGroup.Name)'."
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
	if ($Low -eq $Base -or $Low.StartsWith("$Base\")) {
		if ($Low -eq "$Base\usr\bin") { return 15 }
		return 3
	}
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
### DUAL-HOME XDG JUNCTIONS MSYS2
### ================================
function Sync-DualHomeJunctions {
	param([string]$MsysBase, [string]$UserBase)
	$MsysUser = if ($env:MSYS2_USER) { $env:MSYS2_USER } else { $env:USERNAME }
	$MsysHome = if ($env:MSYS2_HOME) { $env:MSYS2_HOME } elseif ($env:MSYS_HOME) { $env:MSYS_HOME } else { Join-Path $MsysBase "home\$MsysUser" }
	$MsysShare = Join-Path $MsysHome ".local\share"
	$WinShare  = Join-Path $UserBase ".local\share"
	if (-not (Test-Path -LiteralPath $MsysShare)) { return }
	if (-not (Test-Path -LiteralPath $WinShare)) {
		New-Item -ItemType Directory -Path $WinShare -Force | Out-Null
	}
	foreach ($Repo in @("setup", "shell")) {
		$Src = Join-Path $MsysShare $Repo
		$Dst = Join-Path $WinShare $Repo
		if (-not (Test-Path -LiteralPath $Src)) { continue }
		$Existing = Get-Item -LiteralPath $Dst -Force -ErrorAction SilentlyContinue
		if ($Existing) {
			$IsReparse = [bool]($Existing.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
			if ($IsReparse) {
				$CurTarget = @($Existing.Target)[0]
				if ($CurTarget -and ($CurTarget.TrimEnd('\') -ieq $Src.TrimEnd('\')) -and (Test-Path -LiteralPath $CurTarget)) { continue }
				Remove-Item -LiteralPath $Dst -Force -ErrorAction Stop
			} else {
				$HasItems = (Get-ChildItem -LiteralPath $Dst -Force -ErrorAction SilentlyContinue | Select-Object -First 1)
				if ($HasItems) {
					Write-Warning "Pasta real nao-vazia preservada em '$Dst' (esperado Junction -> '$Src')."
					continue
				}
				Remove-Item -LiteralPath $Dst -Force -ErrorAction Stop
			}
		}
		New-Item -ItemType Junction -Path $Dst -Target $Src | Out-Null
	}
}
Sync-DualHomeJunctions -MsysBase $MsysRoot -UserBase $env:USERPROFILE

Write-Host "[V] Configuracao PowerShell (pwsh) finalizada com sucesso!" -ForegroundColor Green
