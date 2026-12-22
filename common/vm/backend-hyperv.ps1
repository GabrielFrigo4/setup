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
	} finally {
		$ErrorActionPreference = $prev
	}
}

if (-not (Get-Command Get-VM -ErrorAction SilentlyContinue)) {
	Write-Error "Módulo Hyper-V indisponível. Execute Setup\windows\native\hyper-v.cmd como Administrador."
	exit 1
}

$vmDir = Join-Path (Join-Path $env:ProgramData "UniversalVMs") $VmName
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
	Write-Error "Nenhum VMSwitch Hyper-V encontrado (Default Switch/Internal/External)."
	exit 1
}

function _New-SeedVhdx([string]$IsoSrc, [string]$OutVhdx) {
	$isoImg = $null; $vhdMounted = $false
	try {
		if (Test-Path -LiteralPath $OutVhdx) { Remove-Item -LiteralPath $OutVhdx -Force }
		New-VHD -Path $OutVhdx -SizeBytes 8MB -Dynamic | Out-Null
		$disk = Mount-VHD -Path $OutVhdx -PassThru | Get-Disk
		$vhdMounted = $true
		Initialize-Disk -Number $disk.Number -PartitionStyle MBR -ErrorAction Stop | Out-Null
		$part = New-Partition -DiskNumber $disk.Number -UseMaximumSize -AssignDriveLetter -ErrorAction Stop
		Format-Volume -Partition $part -FileSystem FAT -NewFileSystemLabel "CIDATA" -Confirm:$false -ErrorAction Stop | Out-Null
		$isoImg = Mount-DiskImage -ImagePath $IsoSrc -PassThru -ErrorAction Stop
		$isoDrive = ($isoImg | Get-Volume).DriveLetter
		$vhdDrive = ($part | Get-Volume).DriveLetter
		if ($isoDrive -and $vhdDrive) {
			Copy-Item -Path "$($isoDrive):\*" -Destination "$($vhdDrive):\" -Recurse -Force
			return $true
		}
		return $false
	} catch {
		Write-Warning "Seed VHDX fallback para DVD: $_"
		return $false
	} finally {
		if ($isoImg) { Dismount-DiskImage -ImagePath $IsoSrc -ErrorAction SilentlyContinue | Out-Null }
		if ($vhdMounted) { Dismount-VHD -Path $OutVhdx -ErrorAction SilentlyContinue | Out-Null }
	}
}

switch ($Action) {
	"create" {
		if (Get-VM -Name $VmName -ErrorAction SilentlyContinue) {
			Write-Error "VM '$VmName' já existe no Hyper-V."
			exit 1
		}
		New-Item -ItemType Directory -Path $vmDir -Force | Out-Null
		$diskBytes = _Parse-ByteSize $DiskSize
		$memBytes = _Parse-ByteSize $Memory
		if ($GuestId -eq "wn" -or $ImagePath -match '\.iso$') {
			if (Get-Command New-VHD -ErrorAction SilentlyContinue) {
				New-VHD -Path $vhdxPath -SizeBytes $diskBytes -Dynamic | Out-Null
			} elseif (Get-Command qemu-img -ErrorAction SilentlyContinue) {
				& qemu-img create -f vhdx -o subformat=dynamic $vhdxPath $DiskSize | Out-Null
				if ($LASTEXITCODE -ne 0) {
					Write-Error "Falha ao criar '$vhdxPath' via qemu-img (código $LASTEXITCODE)."
					exit $LASTEXITCODE
				}
				_Clear-VhdxAttributes $vhdxPath
			} else {
				Write-Error "New-VHD ou qemu-img necessário para criar '$vhdxPath'."
				exit 1
			}
			$swName = _Resolve-VmSwitch
			New-VM -Name $VmName -MemoryStartupBytes $memBytes -Generation 2 -VHDPath $vhdxPath -SwitchName $swName -Confirm:$false | Out-Null
			Set-VMProcessor -VMName $VmName -Count $Cpus
			Set-VMFirmware -VMName $VmName -EnableSecureBoot Off
			$dvd1 = Add-VMDvdDrive -VMName $VmName -Path $ImagePath -Passthru
			Set-VMFirmware -VMName $VmName -FirstBootDevice $dvd1
			if ($IsoPath -and (Test-Path -LiteralPath $IsoPath)) {
				$localIso = Join-Path $vmDir "cidata.iso"
				Copy-Item -LiteralPath $IsoPath -Destination $localIso -Force
				$localSeedVhdx = Join-Path $vmDir "cidata.vhdx"
				if (_New-SeedVhdx $localIso $localSeedVhdx) {
					Add-VMHardDiskDrive -VMName $VmName -Path $localSeedVhdx | Out-Null
				} else {
					Add-VMDvdDrive -VMName $VmName -Path $localIso | Out-Null
				}
			}
			Start-VM -Name $VmName | Out-Null
			if ($GuestId -eq "wn") {
				for ($i = 0; $i -lt 150; $i++) {
					$ips = (Get-VMNetworkAdapter -VMName $VmName -ErrorAction SilentlyContinue).IPAddresses | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' }
					if ($ips) { break }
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
				if ($LASTEXITCODE -ne 0) {
					Write-Error "Falha ao converter '$ImagePath' para VHDX via qemu-img (código $LASTEXITCODE)."
					exit $LASTEXITCODE
				}
				_Clear-VhdxAttributes $vhdxPath
			} elseif ($ImagePath -match '\.vhd$' -and (Get-Command Convert-VHD -ErrorAction SilentlyContinue)) {
				Convert-VHD -Path $ImagePath -DestinationPath $vhdxPath -VHDType Dynamic | Out-Null
			} elseif ($ImagePath -match '\.vhdx$') {
				Copy-Item -LiteralPath $ImagePath -Destination $vhdxPath -Force
				_Clear-VhdxAttributes $vhdxPath
			} else {
				Write-Error "Instale qemu-img (ou use Convert-VHD para .vhd) para converter '$ImagePath' para VHDX."
				exit 1
			}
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
			if ($gen -eq 2) { Set-VMFirmware -VMName $VmName -EnableSecureBoot Off }
			if ($IsoPath -and (Test-Path -LiteralPath $IsoPath)) {
				$localIso = Join-Path $vmDir "cidata.iso"
				Copy-Item -LiteralPath $IsoPath -Destination $localIso -Force
				Add-VMDvdDrive -VMName $VmName -Path $localIso | Out-Null
			}
			Start-VM -Name $VmName | Out-Null
			$guestIp = ""
			for ($i = 0; $i -lt 45; $i++) {
				$guestIp = _Get-VmIpv4 $VmName
				if ($guestIp) { break }
				Start-Sleep -Seconds 2
			}
			Write-Output "VM '$VmName' iniciada no Hyper-V."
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
		try {
			$vm = Get-VM -Name $VmName -ErrorAction Stop
		} catch {
			if ($_.Exception.Message -match 'permiss|authoriz|access|denied|autoriza') {
				Write-Error "Sem permissão no Hyper-V. Abra como Administrador ou adicione seu usuário ao grupo 'Hyper-V Administrators'."
				exit 2
			}
			exit 1
		}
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
		Stop-VM -Name $VmName -TurnOff -Force -Confirm:$false -ErrorAction SilentlyContinue
		Get-VMSnapshot -VMName $VmName -ErrorAction SilentlyContinue | Remove-VMSnapshot -Confirm:$false -ErrorAction SilentlyContinue
		Remove-VM -Name $VmName -Force -Confirm:$false -ErrorAction SilentlyContinue
		if (Test-Path -LiteralPath $vmDir) { Remove-Item -LiteralPath $vmDir -Recurse -Force -ErrorAction SilentlyContinue }
		Write-Output "VM '$VmName' removida sem vestígios."
	}
	default {
		Write-Error "Ação Hyper-V desconhecida: $Action"
		exit 1
	}
}
