# ----------------------------------------------------------------
# Recipe: Windows Emacs Daemon, Launcher & Associations
# ----------------------------------------------------------------

$ErrorActionPreference = 'Stop'

$UserHome     = $env:USERPROFILE
$AppData      = $env:APPDATA
$LocalAppData = $env:LOCALAPPDATA
$MsysRoot     = if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { "C:\msys64" }

$RunEmacsExe    = Join-Path $MsysRoot "ucrt64\bin\runemacs.exe"
$EmacsClientExe = Join-Path $MsysRoot "ucrt64\bin\emacsclientw.exe"
$EmacsClientCli = Join-Path $MsysRoot "ucrt64\bin\emacsclient.exe"
$InitDir        = Join-Path $UserHome ".emacs.d"
$ServerFile     = Join-Path $InitDir "var\server\auth\server"

if (-not (Test-Path -LiteralPath $RunEmacsExe) -or -not (Test-Path -LiteralPath $EmacsClientExe) -or -not (Test-Path -LiteralPath $EmacsClientCli)) {
	Write-Warning "Emacs binaries not found under '$MsysRoot\ucrt64\bin'. Skipping Emacs native setup."
	return
}

### ================================
### HKCU ENVIRONMENT & REGISTRY
### ================================
Write-Host "[*] Configuring HKCU EMACS_SERVER_FILE and .el associations..." -ForegroundColor Cyan

$EnvRegPath = "HKCU:\Environment"
if (-not (Test-Path -LiteralPath $EnvRegPath)) {
	New-Item -Path $EnvRegPath -Force | Out-Null
}
New-ItemProperty -Path $EnvRegPath -Name "EMACS_SERVER_FILE" `
	-Value "%USERPROFILE%\.emacs.d\var\server\auth\server" `
	-PropertyType ExpandString -Force | Out-Null
$env:EMACS_SERVER_FILE = $ServerFile

$EmacsDataDir = Join-Path $LocalAppData "Emacs"
New-Item -ItemType Directory -Path $EmacsDataDir -Force | Out-Null
$LauncherVbs  = Join-Path $EmacsDataDir "emacs-launch.vbs"

$VbsBody = @"
Option Explicit
Dim shell, fso, runEmacs, emacsClient, emacsClientCli, initDir, serverFile, homeDir
Dim cmdPing, cmdDaemon, cmdClient, cmdFallback, i, argsStr, a, daemonReady

Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

homeDir = shell.ExpandEnvironmentStrings("%USERPROFILE%")
runEmacs = "$RunEmacsExe"
emacsClient = "$EmacsClientExe"
emacsClientCli = "$EmacsClientCli"
initDir = homeDir & "\.emacs.d"
serverFile = initDir & "\var\server\auth\server"

daemonReady = False
cmdPing = """" & emacsClientCli & """ --server-file """ & serverFile & """ --eval ""t"""
If fso.FileExists(serverFile) Then
	If shell.Run(cmdPing, 0, True) = 0 Then
		daemonReady = True
	Else
		On Error Resume Next
		fso.DeleteFile serverFile, True
		On Error GoTo 0
	End If
End If

If Not daemonReady Then
	cmdDaemon = """" & runEmacs & """ --no-site-file --fg-daemon --init-directory """ & initDir & """"
	shell.Run cmdDaemon, 0, False
	For i = 1 To 80
		WScript.Sleep 250
		If fso.FileExists(serverFile) Then
			If shell.Run(cmdPing, 0, True) = 0 Then
				daemonReady = True
				Exit For
			End If
		End If
	Next
End If

argsStr = ""
For Each a In WScript.Arguments
	argsStr = argsStr & " """ & a & """"
Next

If daemonReady Then
	cmdClient = """" & emacsClient & """ --no-wait --create-frame --server-file """ & serverFile & """" & argsStr
	shell.Run cmdClient, 0, False
Else
	cmdFallback = """" & runEmacs & """ --no-site-file --init-directory """ & initDir & """" & argsStr
	shell.Run cmdFallback, 1, False
End If
"@
$VbsCrlf = ($VbsBody -replace "`r?`n", "`r`n")
[System.IO.File]::WriteAllText($LauncherVbs, $VbsCrlf, [System.Text.UTF8Encoding]::new($false))

$WscriptExe = Join-Path $env:SystemRoot "System32\wscript.exe"
$LaunchCmd  = "`"$WscriptExe`" //B `"$LauncherVbs`" `"%1`""
$IconSpec   = "`"$RunEmacsExe`",0"

$ClassesBase = "HKCU:\Software\Classes"
foreach ($subKey in @(
	".el",
	"el_auto_file\DefaultIcon",
	"el_auto_file\shell\open\command",
	"Applications\emacsclientw.exe\shell\open\command"
)) {
	New-Item -Path (Join-Path $ClassesBase $subKey) -Force | Out-Null
}
Set-Item -Path (Join-Path $ClassesBase ".el") -Value "el_auto_file"
Set-Item -Path (Join-Path $ClassesBase "el_auto_file\DefaultIcon") -Value $IconSpec
Set-Item -Path (Join-Path $ClassesBase "el_auto_file\shell\open\command") -Value $LaunchCmd
Set-Item -Path (Join-Path $ClassesBase "Applications\emacsclientw.exe\shell\open\command") -Value $LaunchCmd

### ================================
### STARTUP & START MENU SHORTCUTS
### ================================
Write-Host "[*] Generating unified Emacs shortcuts..." -ForegroundColor Cyan

function New-EmacsShortcut {
	param(
		[string]$TargetPath,
		[string]$ShortcutPath,
		[string]$Arguments = "",
		[string]$Description = "",
		[string]$IconLocation = ""
	)
	$folder = Split-Path -Path $ShortcutPath -Parent
	if (-not (Test-Path -LiteralPath $folder)) {
		New-Item -ItemType Directory -Path $folder -Force | Out-Null
	}
	$wsh = New-Object -ComObject WScript.Shell
	$sc = $wsh.CreateShortcut($ShortcutPath)
	$sc.TargetPath = $TargetPath
	if ($Arguments)    { $sc.Arguments = $Arguments }
	if ($Description)  { $sc.Description = $Description }
	if ($IconLocation) { $sc.IconLocation = $IconLocation }
	$sc.Save()
}

$StartupFolder     = Join-Path $AppData "Microsoft\Windows\Start Menu\Programs\Startup"
$TargetFolderEmacs = Join-Path $AppData "Microsoft\Windows\Start Menu\Programs\Custom\Emacs"

New-EmacsShortcut -TargetPath $RunEmacsExe `
	-ShortcutPath (Join-Path $StartupFolder "Emacs-Daemon.lnk") `
	-Arguments "--no-site-file --fg-daemon --init-directory `"$InitDir`"" `
	-Description "Start GNU Emacs Daemon on login" `
	-IconLocation $IconSpec

New-EmacsShortcut -TargetPath $WscriptExe `
	-ShortcutPath (Join-Path $TargetFolderEmacs "Emacs.lnk") `
	-Arguments "//B `"$LauncherVbs`"" `
	-Description "GNU Emacs (auto-starts daemon if needed)" `
	-IconLocation $IconSpec

$StaleClientLnk = Join-Path $TargetFolderEmacs "Emacs Client.lnk"
if (Test-Path -LiteralPath $StaleClientLnk) {
	Remove-Item -LiteralPath $StaleClientLnk -Force
}

Write-Host "[V] Emacs Windows integration completed." -ForegroundColor Green
