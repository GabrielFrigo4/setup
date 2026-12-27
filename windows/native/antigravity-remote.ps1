#Requires -Version 7.0
# ----------------------------------------------------------------
# Recipe: Google Antigravity CLI Remote Control Daemon (Windows)
# ----------------------------------------------------------------
[CmdletBinding()]
param (
	[string]$RemoteName = $(if ($env:ANTIGRAVITY_REMOTE_NAME) { $env:ANTIGRAVITY_REMOTE_NAME } else { "Windows" })
)

$ErrorActionPreference = "Stop"

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
	[Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $IsAdmin) {
	throw "Execute este script em um terminal PowerShell elevado (Administrador)."
}

function Resolve-AgyBinary {
	$cmd = Get-Command agy -ErrorAction SilentlyContinue
	if ($cmd -and $cmd.Source) {
		$item = Get-Item -LiteralPath $cmd.Source -ErrorAction SilentlyContinue
		if ($item -and $item.LinkType -eq "SymbolicLink" -and $item.Target) {
			$target = if ($item.Target -is [array]) { $item.Target[0] } else { $item.Target }
			if (Test-Path -LiteralPath $target) { return $target }
		}
		return $cmd.Source
	}

	$candidates = @(
		(Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\agy.exe"),
		(Join-Path $env:ProgramFiles "Antigravity\agy.exe")
	)
	foreach ($cand in $candidates) {
		if (Test-Path -LiteralPath $cand) { return $cand }
	}

	$wingetPkg = Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages") -Filter "agy.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
	if ($wingetPkg) { return $wingetPkg.FullName }

	throw "Binario 'agy' nao encontrado. Instale o Google Antigravity CLI antes de continuar."
}

$AgyBin = Resolve-AgyBinary
Write-Host "[*] Binario agy: $AgyBin" -ForegroundColor Cyan

$CfgDir = Join-Path $env:USERPROFILE ".gemini\config"
$CfgFile = Join-Path $CfgDir "config.json"
if (-not (Test-Path -LiteralPath $CfgDir)) {
	New-Item -ItemType Directory -Path $CfgDir -Force | Out-Null
}

$Data = [ordered]@{}
if (Test-Path -LiteralPath $CfgFile) {
	$RawContent = Get-Content -LiteralPath $CfgFile -Raw -Encoding UTF8
	$Raw = if ($null -ne $RawContent) { $RawContent.Trim() } else { "" }
	if ($Raw) {
		$Parsed = $Raw | ConvertFrom-Json -AsHashtable
		if ($Parsed -is [System.Collections.IDictionary]) {
			$Data = $Parsed
		}
	}
}

if (-not $Data.Contains("userSettings") -or -not ($Data["userSettings"] -is [System.Collections.IDictionary])) {
	$Data["userSettings"] = [ordered]@{}
}

$CurrentRemote = $Data["userSettings"]["cliRemoteControlHostname"]
$HadLegacyKey = $Data["userSettings"].Contains("remoteControlHostname")
if ($HadLegacyKey) {
	$Data["userSettings"].Remove("remoteControlHostname")
}
$ConfigChanged = ($CurrentRemote -cne $RemoteName) -or $HadLegacyKey
if ($ConfigChanged) {
	$Data["userSettings"]["cliRemoteControlHostname"] = $RemoteName
	$Json = ($Data | ConvertTo-Json -Depth 16) -replace "`r`n", "`n"
	$TmpFile = Join-Path $CfgDir (".config." + [Guid]::NewGuid().ToString("N") + ".tmp")
	try {
		[System.IO.File]::WriteAllText($TmpFile, $Json + "`n", [System.Text.UTF8Encoding]::new($false))
		Move-Item -LiteralPath $TmpFile -Destination $CfgFile -Force
	} catch {
		if (Test-Path -LiteralPath $TmpFile) { Remove-Item -LiteralPath $TmpFile -Force -ErrorAction SilentlyContinue }
		throw
	}
	Write-Host "[v] Hostname remoto definido: $RemoteName ($CfgFile)" -ForegroundColor Green
} else {
	Write-Host "[v] Hostname remoto ja configurado: $RemoteName" -ForegroundColor Green
}

$RunKeys = @(
	"HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
	"HKLM:\Software\Microsoft\Windows\CurrentVersion\Run"
)
foreach ($rk in $RunKeys) {
	if (Test-Path -LiteralPath $rk) {
		$props = (Get-Item -LiteralPath $rk).Property
		foreach ($p in $props) {
			if ($p -match 'antigravity') {
				Remove-ItemProperty -LiteralPath $rk -Name $p -Force
				Write-Host "[!] Autostart duplicado removido de ${rk}: $p" -ForegroundColor Yellow
			}
		}
	}
}

$StartupDir = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Startup"
if (Test-Path -LiteralPath $StartupDir) {
	Get-ChildItem -LiteralPath $StartupDir -Filter "*antigravity*" -ErrorAction SilentlyContinue | ForEach-Object {
		Remove-Item -LiteralPath $_.FullName -Force
		Write-Host "[!] Atalho de Startup duplicado removido: $($_.Name)" -ForegroundColor Yellow
	}
}

$AppProcs = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '^Antigravity(\s+IDE)?$' }
if ($AppProcs) {
	Write-Warning "Antigravity App esta em execucao; feche-o para evitar sessao remota duplicada."
}

$WorkDir = Join-Path $env:USERPROFILE "Workspace"
if (-not (Test-Path -LiteralPath $WorkDir)) {
	New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
}

$CliDir = Join-Path $env:USERPROFILE ".gemini\antigravity-cli"
$CliSettingsFile = Join-Path $CliDir "settings.json"
if (-not (Test-Path -LiteralPath $CliDir)) {
	New-Item -ItemType Directory -Path $CliDir -Force | Out-Null
}
$CliData = [ordered]@{}
if (Test-Path -LiteralPath $CliSettingsFile) {
	$CliRaw = Get-Content -LiteralPath $CliSettingsFile -Raw -Encoding UTF8
	if ($CliRaw -and $CliRaw.Trim()) {
		$CliParsed = $CliRaw.Trim() | ConvertFrom-Json -AsHashtable
		if ($CliParsed -is [System.Collections.IDictionary]) { $CliData = $CliParsed }
	}
}
$Trusted = @()
if ($CliData.Contains("trustedWorkspaces") -and $CliData["trustedWorkspaces"]) {
	$Trusted = @($CliData["trustedWorkspaces"])
}
if ($Trusted -notcontains $WorkDir) {
	$Trusted += $WorkDir
	$CliData["trustedWorkspaces"] = $Trusted
	$CliJson = ($CliData | ConvertTo-Json -Depth 16) -replace "`r`n", "`n"
	$CliTmpFile = Join-Path $CliDir (".settings." + [Guid]::NewGuid().ToString("N") + ".tmp")
	try {
		[System.IO.File]::WriteAllText($CliTmpFile, $CliJson + "`n", [System.Text.UTF8Encoding]::new($false))
		Move-Item -LiteralPath $CliTmpFile -Destination $CliSettingsFile -Force
	} catch {
		if (Test-Path -LiteralPath $CliTmpFile) { Remove-Item -LiteralPath $CliTmpFile -Force -ErrorAction SilentlyContinue }
		throw
	}
	$ConfigChanged = $true
	Write-Host "[v] Workspace confiavel registrado: $WorkDir ($CliSettingsFile)" -ForegroundColor Green
}

$TaskName = "AntigravityCliDaemon"
$Task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
$TaskWorkDirChanged = $false
$TaskExeChanged = $false
if (-not $Task) {
	Write-Host "[*] Registrando daemon via agy remote-control start --name $RemoteName..." -ForegroundColor Cyan
	& $AgyBin remote-control start --name $RemoteName 2>&1 | Out-Null
	$Task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
}

if (-not $Task) {
	$Action = New-ScheduledTaskAction -Execute $AgyBin -Argument "remote-control serve" -WorkingDirectory $WorkDir
	$Trigger = New-ScheduledTaskTrigger -AtStartup
	$Principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType S4U -RunLevel Highest
	$Settings = New-ScheduledTaskSettingsSet `
		-AllowStartIfOnBatteries `
		-DontStopIfGoingOnBatteries `
		-StartWhenAvailable `
		-ExecutionTimeLimit ([TimeSpan]::Zero) `
		-RestartCount 999 `
		-RestartInterval (New-TimeSpan -Minutes 1) `
		-MultipleInstances IgnoreNew
	Register-ScheduledTask -TaskName $TaskName -Action $Action -Trigger $Trigger -Principal $Principal -Settings $Settings -Force | Out-Null
	Write-Host "[v] Tarefa '$TaskName' registrada." -ForegroundColor Green
} else {
	$TaskWorkDirChanged = $Task.Actions[0].WorkingDirectory -ine $WorkDir
	$TaskExeChanged = $Task.Actions[0].Execute -ine $AgyBin
	$Action = New-ScheduledTaskAction -Execute $AgyBin -Argument "remote-control serve" -WorkingDirectory $WorkDir
	$Trigger = New-ScheduledTaskTrigger -AtStartup
	$Principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType S4U -RunLevel Highest
	$Settings = New-ScheduledTaskSettingsSet `
		-AllowStartIfOnBatteries `
		-DontStopIfGoingOnBatteries `
		-StartWhenAvailable `
		-ExecutionTimeLimit ([TimeSpan]::Zero) `
		-RestartCount 999 `
		-RestartInterval (New-TimeSpan -Minutes 1) `
		-MultipleInstances IgnoreNew
	Set-ScheduledTask -TaskName $TaskName -Action $Action -Trigger $Trigger -Principal $Principal -Settings $Settings | Out-Null
	Write-Host "[v] Tarefa '$TaskName' endurecida (boot, S4U, Highest, auto-restart)." -ForegroundColor Green
}

$TaskNow = Get-ScheduledTask -TaskName $TaskName
if (($ConfigChanged -or $TaskWorkDirChanged -or $TaskExeChanged) -and $TaskNow.State -eq "Running") {
	Stop-ScheduledTask -TaskName $TaskName
	Start-Sleep -Seconds 1
	Start-ScheduledTask -TaskName $TaskName
} elseif ($TaskNow.State -ne "Running") {
	Start-ScheduledTask -TaskName $TaskName
}

powercfg /change standby-timeout-ac 0
if ($LASTEXITCODE -ne 0) { throw "Falha ao configurar powercfg standby-timeout-ac 0." }
powercfg /change hibernate-timeout-ac 0
if ($LASTEXITCODE -ne 0) { throw "Falha ao configurar powercfg hibernate-timeout-ac 0." }
Write-Host "[v] Energia AC configurada (standby-timeout-ac=0, hibernate-timeout-ac=0)." -ForegroundColor Green

& $AgyBin remote-control status
