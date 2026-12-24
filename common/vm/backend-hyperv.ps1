# ----------------------------------------------------------------
# Backend: Windows Hyper-V VM Lifecycle
# ----------------------------------------------------------------
param(
	[Parameter(Mandatory=$true)][string]$Action,
	[Parameter(Mandatory=$true)][string]$VmName,
	[string]$GuestId = "lx",
	[string]$ImagePath = "",
	[string]$IsoPath = "",
	[string]$Memory = "2GB",
	[int]$Cpus = 2,
	[string]$DiskSize = "20GB"
)

$ErrorActionPreference = "Stop"
$ConfirmPreference = "None"
$ProgressPreference = "SilentlyContinue"

function _Parse-ByteSize([string]$val) {
	if ($val -match '^(\d+)[gG][bB]?$') { return ([int64]$Matches[1] * 1GB) }
	if ($val -match '^(\d+)[mM][bB]?$') { return ([int64]$Matches[1] * 1MB) }
	return 2GB
}

function _Clear-VhdxAttributes([string]$Path) {
	if (-not (Test-Path -LiteralPath $Path)) { return }
	$prev = $ErrorActionPreference
	$ErrorActionPreference = "Continue"
	try {
		& fsutil sparse setflag $Path 0 2>$null | Out-Null
		& compact /u $Path 2>$null | Out-Null
	} finally { $ErrorActionPreference = $prev }
}

function _Handle-HvError($Err) {
	$msg = $Err.Exception.Message
	if ($msg -match 'permiss|authoriz|access|denied|autoriza') {
		Write-Error "Sem permissão no Hyper-V. Abra como Administrador ou adicione seu usuário ao grupo 'Hyper-V Administrators' (SID S-1-5-32-578) e faça logoff/logon."
		exit 2
	}
	Write-Error $msg
	exit 1
}

function _Remove-VmArtifacts([string]$Name, [string]$Dir) {
	Stop-VM -Name $Name -TurnOff -Force -Confirm:$false -ErrorAction SilentlyContinue
	Get-VMSnapshot -VMName $Name -ErrorAction SilentlyContinue | Remove-VMSnapshot -Confirm:$false -ErrorAction SilentlyContinue
	Remove-VM -Name $Name -Force -Confirm:$false -ErrorAction SilentlyContinue
	if ($Dir -and (Test-Path -LiteralPath $Dir)) { Remove-Item -LiteralPath $Dir -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($VmName -notmatch '^[A-Za-z0-9._-]+$' -or $VmName -match '\.\.') {
	Write-Error "Nome de VM inválido '$VmName' (use apenas [A-Za-z0-9._-], sem '..')."
	exit 1
}
if (-not (Get-Command Get-VM -ErrorAction SilentlyContinue)) {
	Write-Error "Módulo Hyper-V indisponível. Execute Setup\windows\native\hyper-v.cmd como Administrador."
	exit 1
}

$vmRoot = if ($env:HYPERV_VM_DIR) { $env:HYPERV_VM_DIR } else { Join-Path $env:ProgramData "UniversalVMs" }
$vmDir = Join-Path $vmRoot $VmName
$vhdxPath = Join-Path $vmDir "$VmName.vhdx"

function _Get-VmIpv4([string]$TargetVm) {
	$adapters = Get-VMNetworkAdapter -VMName $TargetVm -ErrorAction SilentlyContinue
	$ips = @($adapters | Select-Object -ExpandProperty IPAddresses -ErrorAction SilentlyContinue | Where-Object {
		$_ -match '^\d+\.\d+\.\d+\.\d+$' -and $_ -notmatch '^(169\.254\.|127\.|0\.)'
	})
	if ($ips.Count -gt 0) { return $ips[0] }
	foreach ($ad in $adapters) {
		if ($ad.MacAddress -and $ad.MacAddress.Length -eq 12) {
			$mac = ($ad.MacAddress -replace '(.{2})(?=.)', '$1-').ToUpper()
			$nb = Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
				$_.LinkLayerAddress -and $_.LinkLayerAddress.ToUpper() -eq $mac -and
				$_.State -in @('Reachable', 'Stale', 'Delay', 'Probe', 'Permanent') -and
				$_.IPAddress -notmatch '^(169\.254\.|127\.|0\.)'
			} | Select-Object -First 1
			if ($nb) { return $nb.IPAddress }
		}
	}
	return ""
}

function _Resolve-VmSwitch() {
	$def = Get-VMSwitch -Name "Default Switch" -ErrorAction SilentlyContinue | Select-Object -First 1
	if ($def) { return $def.Name }
	$alt = Get-VMSwitch -ErrorAction SilentlyContinue | Where-Object { $_.SwitchType -in @('Internal', 'External') } | Select-Object -First 1
	if ($alt) { return $alt.Name }
	throw "Nenhum VMSwitch Hyper-V encontrado (Default Switch/Internal/External)."
}

try {
	switch ($Action) {
		"create" {
			if (Get-VM -Name $VmName -ErrorAction SilentlyContinue) {
				Write-Error "VM '$VmName' já existe no Hyper-V."
				exit 1
			}
			try {
				New-Item -ItemType Directory -Path $vmDir -Force | Out-Null
				$diskBytes = _Parse-ByteSize $DiskSize
				$memBytes = _Parse-ByteSize $Memory
				if ($GuestId -eq "wn" -or $ImagePath -match '\.iso$') {
					if (Get-Command New-VHD -ErrorAction SilentlyContinue) {
						New-VHD -Path $vhdxPath -SizeBytes $diskBytes -Dynamic | Out-Null
					} elseif (Get-Command qemu-img -ErrorAction SilentlyContinue) {
						& qemu-img create -f vhdx -o subformat=dynamic $vhdxPath $DiskSize | Out-Null
						if ($LASTEXITCODE -ne 0) { throw "Falha ao criar '$vhdxPath' via qemu-img (código $LASTEXITCODE)." }
						_Clear-VhdxAttributes $vhdxPath
					} else { throw "New-VHD ou qemu-img necessário para criar '$vhdxPath'." }
					$swName = _Resolve-VmSwitch
					$gen = if ($GuestId -eq "ob") { 1 } else { 2 }
					New-VM -Name $VmName -MemoryStartupBytes $memBytes -Generation $gen -VHDPath $vhdxPath -SwitchName $swName -Confirm:$false | Out-Null
					Set-VMProcessor -VMName $VmName -Count $Cpus
					if ($gen -eq 1) {
						Set-VMComPort -VMName $VmName -Number 1 -Path "\\.\pipe\$VmName-com1"
						Set-VMDvdDrive -VMName $VmName -Path $ImagePath | Out-Null
						Set-VMBios -VMName $VmName -StartupOrder @("CD", "IDE", "LegacyNetworkAdapter", "Floppy")
					} else {
						Set-VMFirmware -VMName $VmName -EnableSecureBoot Off
						$dvd1 = Add-VMDvdDrive -VMName $VmName -Path $ImagePath -Passthru
						Set-VMFirmware -VMName $VmName -FirstBootDevice $dvd1
					}
					if ($IsoPath -and (Test-Path -LiteralPath $IsoPath)) {
						$localIso = Join-Path $vmDir "cidata.iso"
						Copy-Item -LiteralPath $IsoPath -Destination $localIso -Force
						Add-VMDvdDrive -VMName $VmName -Path $localIso | Out-Null
					}
					Start-VM -Name $VmName | Out-Null
					if ($GuestId -eq "wn") {
						for ($i = 0; $i -lt 150; $i++) {
							if (_Get-VmIpv4 $VmName) { break }
							Start-Sleep -Seconds 2
						}
						Write-Output "VM Windows '$VmName' iniciada no Hyper-V (instalação unattended em andamento)."
					} else {
						Write-Output "VM '$VmName' iniciada no Hyper-V via ISO (abra o console com 'console' para concluir a instalação)."
					}
				} else {
					if (Get-Command qemu-img -ErrorAction SilentlyContinue) {
						$srcFmt = if ($ImagePath -match '\.(raw|img)$') { "raw" } elseif ($ImagePath -match '\.vhd$') { "vpc" } elseif ($ImagePath -match '\.vhdx$') { "vhdx" } else { "qcow2" }
						& qemu-img convert -f $srcFmt -O vhdx -o subformat=dynamic $ImagePath $vhdxPath
						if ($LASTEXITCODE -ne 0) { throw "Falha ao converter '$ImagePath' para VHDX via qemu-img (código $LASTEXITCODE)." }
						_Clear-VhdxAttributes $vhdxPath
					} elseif ($ImagePath -match '\.vhd$' -and (Get-Command Convert-VHD -ErrorAction SilentlyContinue)) {
						Convert-VHD -Path $ImagePath -DestinationPath $vhdxPath -VHDType Dynamic | Out-Null
					} elseif ($ImagePath -match '\.vhdx$') {
						Copy-Item -LiteralPath $ImagePath -Destination $vhdxPath -Force
						_Clear-VhdxAttributes $vhdxPath
					} else { throw "Instale qemu-img (ou use Convert-VHD para .vhd) para converter '$ImagePath' para VHDX." }
					if (Get-Command Resize-VHD -ErrorAction SilentlyContinue) {
						try {
							$curSize = (Get-VHD -Path $vhdxPath -ErrorAction Stop).Size
							if ($diskBytes -gt $curSize) { Resize-VHD -Path $vhdxPath -SizeBytes $diskBytes | Out-Null }
						} catch {}
					}
					$gen = if ($GuestId -in @("ob", "nb")) { 1 } else { 2 }
					$swName = _Resolve-VmSwitch
					New-VM -Name $VmName -MemoryStartupBytes $memBytes -Generation $gen -VHDPath $vhdxPath -SwitchName $swName -Confirm:$false | Out-Null
					Set-VMProcessor -VMName $VmName -Count $Cpus
					if ($gen -eq 2) { Set-VMFirmware -VMName $VmName -EnableSecureBoot Off } else { Set-VMComPort -VMName $VmName -Number 1 -Path "\\.\pipe\$VmName-com1" }
					if ($IsoPath -and (Test-Path -LiteralPath $IsoPath)) {
						if ($IsoPath -match '\.img$') {
							if (-not (Get-Command qemu-img -ErrorAction SilentlyContinue)) { throw "qemu-img necessário para converter seed FAT16 '$IsoPath' em VHDX (ou forneça cidata.iso)." }
							$localSeed = Join-Path $vmDir "cidata.vhdx"
							& qemu-img convert -f raw -O vhdx -o subformat=dynamic $IsoPath $localSeed
							if ($LASTEXITCODE -ne 0) { throw "Falha ao converter '$IsoPath' para VHDX via qemu-img (código $LASTEXITCODE)." }
							_Clear-VhdxAttributes $localSeed
							Add-VMHardDiskDrive -VMName $VmName -Path $localSeed | Out-Null
						} else {
							$localIso = Join-Path $vmDir "cidata.iso"
							Copy-Item -LiteralPath $IsoPath -Destination $localIso -Force
							Add-VMDvdDrive -VMName $VmName -Path $localIso | Out-Null
						}
					}
					Start-VM -Name $VmName | Out-Null
					if ($GuestId -ne "nb") {
						for ($i = 0; $i -lt 45; $i++) {
							if (_Get-VmIpv4 $VmName) { break }
							Start-Sleep -Seconds 2
						}
					}
					Write-Output "VM '$VmName' iniciada no Hyper-V."
				}
			} catch {
				_Remove-VmArtifacts $VmName $vmDir
				throw
			}
		}
		"start"   { Start-VM -Name $VmName }
		"ensure"  {
			$vm = Get-VM -Name $VmName -ErrorAction Stop
			if ($vm.State -ne "Running") { Start-VM -Name $VmName | Out-Null }
		}
		"stop"    { Stop-VM -Name $VmName -Force -Confirm:$false }
		"restart" { Restart-VM -Name $VmName -Force -Confirm:$false }
		"status"  {
			$vm = Get-VM -Name $VmName -ErrorAction Stop
			if (-not $vm) { exit 1 }
			$vm | Format-Table Name, State, CPUUsage, MemoryAssigned, Uptime -AutoSize
		}
		"console" { Start-Process "vmconnect.exe" -ArgumentList @("localhost", $VmName) }
		"ip" {
			$foundIp = _Get-VmIpv4 $VmName
			if ($foundIp) { $foundIp }
		}
		"snapshot" {
			$snap = if ($args -and $args.Count -gt 0) { $args[0] } else { "snap-$(Get-Date -Format 'yyyyMMdd-HHmmss')" }
			Checkpoint-VM -Name $VmName -SnapshotName $snap -Confirm:$false
		}
		"destroy" {
			_Remove-VmArtifacts $VmName $vmDir
			Write-Output "VM '$VmName' removida sem vestígios."
		}
		default {
			Write-Error "Ação Hyper-V desconhecida: $Action"
			exit 1
		}
	}
} catch {
	_Handle-HvError $_
}
