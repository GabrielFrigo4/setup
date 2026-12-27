#Requires -Version 5.1
# ----------------------------------------------------------------
# Recipe: Idempotent Podman Machine (WSL2) Bootstrap
# ----------------------------------------------------------------
[CmdletBinding()]
param (
	[switch]$CheckOnly
)

$ErrorActionPreference = "Stop"

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
	throw "wsl.exe nao encontrado no PATH."
}
if (-not (Get-Command podman -ErrorAction SilentlyContinue)) {
	throw "podman nao encontrado no PATH. Instale RedHat.Podman via Winget."
}

$machinesRaw = podman machine list --format "{{.Name}}|{{.Running}}" 2>$null
$machines = @($machinesRaw | Where-Object { $_ -and $_.Trim() })

if ($CheckOnly) {
	Write-Host "[*] Podman machines: $($machines.Count)" -ForegroundColor Cyan
	$machines | ForEach-Object { Write-Host "  $_" }
	return
}

if ($machines.Count -eq 0) {
	Write-Host "[*] Inicializando podman machine (WSL2)..." -ForegroundColor Cyan
	podman machine init
	if ($LASTEXITCODE -ne 0) { throw "Falha ao inicializar podman machine." }
	$machinesRaw = podman machine list --format "{{.Name}}|{{.Running}}" 2>$null
	$machines = @($machinesRaw | Where-Object { $_ -and $_.Trim() })
}

$isRunning = $false
foreach ($m in $machines) {
	if ($m -match '\|true$') { $isRunning = $true; break }
}

if (-not $isRunning) {
	Write-Host "[*] Iniciando podman machine..." -ForegroundColor Cyan
	podman machine start
	if ($LASTEXITCODE -ne 0) { throw "Falha ao iniciar podman machine." }
} else {
	Write-Host "[v] podman machine ja esta em execucao." -ForegroundColor Green
}

podman run --rm alpine echo ok
if ($LASTEXITCODE -ne 0) { throw "Smoke test 'podman run --rm alpine echo ok' falhou." }
Write-Host "[v] Podman + WSL2 operacional!" -ForegroundColor Green
