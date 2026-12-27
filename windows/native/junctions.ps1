#Requires -Version 5.1
# ----------------------------------------------------------------
# Recipe: Idempotent NTFS Junctions (Windows)
# ----------------------------------------------------------------
[CmdletBinding()]
param (
	[switch]$CheckOnly
)

$ErrorActionPreference = "Stop"

$WorkspaceEnv = if ($env:WORKSPACE_DIR) { Join-Path $env:WORKSPACE_DIR "Environment" } else { Join-Path $env:USERPROFILE "Workspace\Environment" }
$UserShare    = Join-Path $env:USERPROFILE ".local\share"
$MsysRoot     = if ($env:MSYS2_ROOT) { $env:MSYS2_ROOT } else { "C:\msys64" }
$MsysShare    = Join-Path $MsysRoot "home\$($env:USERNAME)\.local\share"

$Links = @(
	@{ Link = (Join-Path $UserShare "setup");   Target = (Join-Path $WorkspaceEnv "Setup") },
	@{ Link = (Join-Path $UserShare "shell");   Target = (Join-Path $WorkspaceEnv "Shell") },
	@{ Link = (Join-Path $UserShare "profile"); Target = (Join-Path $WorkspaceEnv "Profile") },
	@{ Link = (Join-Path $UserShare "vault");   Target = (Join-Path $WorkspaceEnv "Vault") },
	@{ Link = (Join-Path $MsysShare "setup");   Target = (Join-Path $WorkspaceEnv "Setup") },
	@{ Link = (Join-Path $MsysShare "shell");   Target = (Join-Path $WorkspaceEnv "Shell") }
)

function Set-SafeJunction {
	param(
		[Parameter(Mandatory)][string]$LinkPath,
		[Parameter(Mandatory)][string]$TargetPath,
		[switch]$DryCheck
	)
	if (-not (Test-Path -LiteralPath $TargetPath)) {
		Write-Warning "Alvo ausente, pulando junction: $TargetPath"
		return
	}
	$resolvedTarget = (Get-Item -LiteralPath $TargetPath -Force).FullName
	$parent = Split-Path -Path $LinkPath -Parent
	if (-not (Test-Path -LiteralPath $parent)) {
		if ($DryCheck) { Write-Host "[!] Diretorio pai ausente: $parent" -ForegroundColor Yellow; return }
		New-Item -ItemType Directory -Path $parent -Force | Out-Null
	}

	$item = Get-Item -LiteralPath $LinkPath -Force -ErrorAction SilentlyContinue
	if ($item) {
		if ($item.LinkType -eq "Junction") {
			$curTarget = if ($item.Target -is [array]) { $item.Target[0] } else { $item.Target }
			if ($curTarget -ieq $resolvedTarget) {
				Write-Host "[v] Junction OK: $LinkPath -> $resolvedTarget" -ForegroundColor Green
				return
			}
			if ($DryCheck) {
				Write-Host "[!] Junction divergente: $LinkPath -> $curTarget (esperado: $resolvedTarget)" -ForegroundColor Yellow
				return
			}
			cmd /c rmdir "`"$LinkPath`""
			if ($LASTEXITCODE -ne 0) { throw "Falha ao remover junction antiga: $LinkPath" }
		} else {
			if (Test-Path -LiteralPath (Join-Path $LinkPath ".git")) {
				$dirty = git -C $LinkPath status --porcelain 2>$null
				if ($dirty) {
					throw "Diretorio '$LinkPath' possui alteracoes Git nao commitadas; recusei substituir por junction."
				}
			}
			if ($DryCheck) {
				Write-Host "[!] Diretorio nao-junction encontrado: $LinkPath (esperado junction -> $resolvedTarget)" -ForegroundColor Yellow
				return
			}
			$backup = "$LinkPath.bak.$(Get-Date -Format 'yyyyMMddHHmmss')"
			Move-Item -LiteralPath $LinkPath -Destination $backup -Force
			Write-Host "[*] Backup criado antes da junction: $backup" -ForegroundColor Yellow
		}
	} elseif ($DryCheck) {
		Write-Host "[!] Junction ausente: $LinkPath -> $resolvedTarget" -ForegroundColor Yellow
		return
	}

	New-Item -ItemType Junction -Path $LinkPath -Target $resolvedTarget | Out-Null
	Write-Host "[v] Junction criada: $LinkPath -> $resolvedTarget" -ForegroundColor Green
}

foreach ($entry in $Links) {
	Set-SafeJunction -LinkPath $entry.Link -TargetPath $entry.Target -DryCheck:$CheckOnly
}
