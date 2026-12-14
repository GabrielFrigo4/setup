#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Windows Unattended Provisioning & VirtIO ISO Engine
# ----------------------------------------------------------------
set -eu

_vm_resolve_virtio_win_iso() {
	_vw_dir="$(_vm_image_cache_dir)"
	_vw_path="${_vw_dir}/virtio-win.iso"
	_vw_url="${VIRTIO_WIN_ISO_URL:-https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/stable-virtio/virtio-win.iso}"
	if [ "${1:-0}" -eq 1 ]; then
		if curl -fsSLI --connect-timeout 10 "${_vw_url}" > "/dev/null" 2>&1; then
			_ui_ok "virtio-win.iso oficial verificado: ${_vw_url}" >&2
		else
			_ui_warn "Sem conectividade para validar virtio-win.iso; URL prevista: ${_vw_url}" >&2
		fi
		printf '%s\n' "${_vw_path}"
		return 0
	fi
	[ -f "${_vw_path}" ] && { printf '%s\n' "${_vw_path}"; return 0; }
	mkdir -p "${_vw_dir}"
	_ui_step "Baixando drivers oficiais virtio-win.iso (Fedora)..." >&2
	curl -fL --http2 --connect-timeout 15 --retry 3 --retry-delay 2 -C - -o "${_vw_path}.part" "${_vw_url}" || {
		rm -f "${_vw_path}.part"
		_ui_err "Falha ao baixar virtio-win.iso de ${_vw_url}." >&2
		return 1
	}
	mv -f "${_vw_path}.part" "${_vw_path}"
	printf '%s\n' "${_vw_path}"
}

_vm_resolve_windows_iso() {
	_wi_iso="${1:-}"
	_wi_dry="${2:-0}"
	if [ -n "${_wi_iso}" ]; then
		if [ "${_wi_dry}" -eq 1 ]; then
			_ui_ok "ISO Windows informada via --iso: ${_wi_iso}" >&2
			printf '%s\n' "${_wi_iso}"
			return 0
		fi
		[ -r "${_wi_iso}" ] || { _ui_err "ISO Windows não encontrada ou ilegível: '${_wi_iso}'."; return 1; }
		printf '%s\n' "${_wi_iso}"
		return 0
	fi
	_wi_dir="$(_vm_image_cache_dir)"
	_wi_path="${_wi_dir}/windows-eval-x64.iso"
	_wi_url="${WINDOWS_ISO_URL:-}"
	if [ -z "${_wi_url}" ]; then
		_wi_eval_page="https://www.microsoft.com/en-us/evalcenter/download-windows-11-enterprise"
		_wi_redir="$(curl -sL --connect-timeout 10 --max-time 15 -A "Mozilla/5.0" "${_wi_eval_page}" 2> "/dev/null" | grep -oE 'https://go\.microsoft\.com/fwlink/p/\?LinkID=[0-9]+' | head -n 1 || true)"
		if [ -n "${_wi_redir}" ]; then
			_wi_url="$(curl -sLI --connect-timeout 10 --max-time 15 -o "/dev/null" -w '%{url_effective}' -A "Mozilla/5.0" "${_wi_redir}" 2> "/dev/null" || true)"
		fi
	fi
	if [ "${_wi_dry}" -eq 1 ]; then
		if [ -n "${_wi_url}" ]; then
			_ui_ok "ISO Windows oficial resolvida dinamicamente: ${_wi_url}" >&2
		else
			_ui_warn "Endpoint Microsoft Evaluation não retornou URL direta sem sessão; use --iso <caminho.iso> ou defina WINDOWS_ISO_URL." >&2
		fi
		printf '%s\n' "${_wi_path}"
		return 0
	fi
	[ -f "${_wi_path}" ] && { printf '%s\n' "${_wi_path}"; return 0; }
	[ -n "${_wi_url}" ] || {
		_ui_err "Não foi possível resolver automaticamente a URL da ISO Windows oficial. Informe --iso <caminho.iso> ou defina WINDOWS_ISO_URL." >&2
		return 1
	}
	mkdir -p "${_wi_dir}"
	_ui_step "Baixando ISO oficial Windows Evaluation..." >&2
	curl -fL --http2 --connect-timeout 15 --retry 3 --retry-delay 2 -C - -o "${_wi_path}.part" "${_wi_url}" || {
		rm -f "${_wi_path}.part"
		_ui_err "Falha ao baixar ISO Windows de ${_wi_url}. Informe --iso <caminho.iso>." >&2
		return 1
	}
	mv -f "${_wi_path}.part" "${_wi_path}"
	printf '%s\n' "${_wi_path}"
}

_vm_build_windows_unattend_iso() {
	_wu_name="$1"
	_wu_user="$2"
	_wu_ip="$3"
	_wu_gw="$4"
	_wu_out="$5"
	_wu_key="$(_vm_find_ssh_pubkey || true)"
	[ -n "${_wu_key}" ] || { _ui_err "Nenhuma chave pública SSH (~/.ssh/id_*.pub) encontrada."; return 1; }

	_wu_tmp="$(mktemp -d)"
	trap 'rm -rf "${_wu_tmp}"' EXIT INT TERM

	cat <<- EOF >| "${_wu_tmp}/autounattend.xml"
		<?xml version="1.0" encoding="utf-8"?>
		<unattend xmlns="urn:schemas-microsoft-com:unattend">
		  <settings pass="windowsPE">
		    <component name="Microsoft-Windows-International-Core-WinPE" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
		      <SetupUILanguage><UILanguage>en-US</UILanguage></SetupUILanguage>
		      <InputLocale>en-US</InputLocale>
		      <SystemLocale>en-US</SystemLocale>
		      <UILanguage>en-US</UILanguage>
		      <UserLocale>en-US</UserLocale>
		    </component>
		    <component name="Microsoft-Windows-PnpCustomizationsWinPE" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
		      <DriverPaths>
		        <PathAndCredentials wcm:action="add" wcm:keyValue="1"><Path>D:\\viostor\\w11\\amd64</Path></PathAndCredentials>
		        <PathAndCredentials wcm:action="add" wcm:keyValue="2"><Path>E:\\viostor\\w11\\amd64</Path></PathAndCredentials>
		        <PathAndCredentials wcm:action="add" wcm:keyValue="3"><Path>F:\\viostor\\w11\\amd64</Path></PathAndCredentials>
		        <PathAndCredentials wcm:action="add" wcm:keyValue="4"><Path>D:\\NetKVM\\w11\\amd64</Path></PathAndCredentials>
		        <PathAndCredentials wcm:action="add" wcm:keyValue="5"><Path>E:\\NetKVM\\w11\\amd64</Path></PathAndCredentials>
		        <PathAndCredentials wcm:action="add" wcm:keyValue="6"><Path>F:\\NetKVM\\w11\\amd64</Path></PathAndCredentials>
		      </DriverPaths>
		    </component>
		    <component name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
		      <DiskConfiguration>
		        <Disk wcm:action="add">
		          <DiskID>0</DiskID>
		          <WillWipeDisk>true</WillWipeDisk>
		          <CreatePartitions>
		            <CreatePartition wcm:action="add"><Order>1</Order><Type>EFI</Type><Size>260</Size></CreatePartition>
		            <CreatePartition wcm:action="add"><Order>2</Order><Type>MSR</Type><Size>128</Size></CreatePartition>
		            <CreatePartition wcm:action="add"><Order>3</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>
		          </CreatePartitions>
		          <ModifyPartitions>
		            <ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>FAT32</Format><Label>System</Label></ModifyPartition>
		            <ModifyPartition wcm:action="add"><Order>2</Order><PartitionID>2</PartitionID></ModifyPartition>
		            <ModifyPartition wcm:action="add"><Order>3</Order><PartitionID>3</PartitionID><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter></ModifyPartition>
		          </ModifyPartitions>
		        </Disk>
		      </DiskConfiguration>
		      <ImageInstall>
		        <OSImage>
		          <InstallTo><DiskID>0</DiskID><PartitionID>3</PartitionID></InstallTo>
		        </OSImage>
		      </ImageInstall>
		      <UserData>
		        <AcceptEula>true</AcceptEula>
		      </UserData>
		    </component>
		  </settings>
		  <settings pass="specialize">
		    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
		      <ComputerName>${_wu_name}</ComputerName>
		      <TimeZone>UTC</TimeZone>
		    </component>
		  </settings>
		  <settings pass="oobeSystem">
		    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
		      <OOBE>
		        <HideEULAPage>true</HideEULAPage>
		        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
		        <ProtectYourPC>3</ProtectYourPC>
		        <SkipMachineOOBE>true</SkipMachineOOBE>
		        <SkipUserOOBE>true</SkipUserOOBE>
		      </OOBE>
		      <UserAccounts>
		        <LocalAccounts>
		          <LocalAccount wcm:action="add">
		            <Name>${_wu_user}</Name>
		            <Group>Administrators</Group>
		            <Password><Value></Value><PlainText>true</PlainText></Password>
		          </LocalAccount>
		        </LocalAccounts>
		      </UserAccounts>
		      <AutoLogon>
		        <Enabled>true</Enabled>
		        <Username>${_wu_user}</Username>
		        <Password><Value></Value><PlainText>true</PlainText></Password>
		        <LogonCount>1</LogonCount>
		      </AutoLogon>
		      <FirstLogonCommands>
		        <SynchronousCommand wcm:action="add">
		          <Order>1</Order>
		          <CommandLine>powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-PSDrive -PSProvider FileSystem | ForEach-Object { \$p = Join-Path \$_.Root 'setup-ssh.ps1'; if (Test-Path \$p) { &amp; \$p; break } }"</CommandLine>
		        </SynchronousCommand>
		      </FirstLogonCommands>
		    </component>
		  </settings>
		</unattend>
	EOF

	cat <<- EOF >| "${_wu_tmp}/setup-ssh.ps1"
		\$ErrorActionPreference = 'SilentlyContinue'
		\$ip = '${_wu_ip}'
		\$gw = '${_wu_gw}'
		if (\$ip -and \$gw) {
			\$nic = Get-NetAdapter | Where-Object { \$_.Status -eq 'Up' } | Select-Object -First 1
			if (\$nic) {
				New-NetIPAddress -InterfaceIndex \$nic.ifIndex -IPAddress \$ip -PrefixLength 24 -DefaultGateway \$gw
				Set-DnsClientServerAddress -InterfaceIndex \$nic.ifIndex -ServerAddresses @('1.1.1.1','9.9.9.9')
			}
		}
		Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
		Start-Service sshd
		Set-Service -Name sshd -StartupType Automatic
		New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22
		\$sshDir = 'C:\\ProgramData\\ssh'
		New-Item -ItemType Directory -Path \$sshDir -Force | Out-Null
		Set-Content -Path (Join-Path \$sshDir 'administrators_authorized_keys') -Value '${_wu_key}' -Encoding Ascii
		icacls (Join-Path \$sshDir 'administrators_authorized_keys') /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null
		\$pwsh7 = 'C:\\Program Files\\PowerShell\\7\\pwsh.exe'
		\$defSh = if (Test-Path \$pwsh7) { \$pwsh7 } else { 'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe' }
		New-ItemProperty -Path 'HKLM:\\SOFTWARE\\OpenSSH' -Name DefaultShell -Value \$defSh -PropertyType String -Force | Out-Null
		Restart-Service sshd
	EOF

	if ! _vm_pack_iso "${_wu_tmp}" "${_wu_out}" "UNATTEND"; then
		rm -rf "${_wu_tmp}"
		trap - EXIT INT TERM
		_ui_err "Nenhum criador de ISO encontrado para gerar autounattend.iso."
		return 1
	fi
	rm -rf "${_wu_tmp}"
	trap - EXIT INT TERM
}

_vm_bhyve_create_windows() {
	_wb_dir="$1"; _wb_name="$2"; _wb_img="$3"; _wb_user="$4"; _wb_ip="$5"; _wb_gw="$6"; _wb_mac="$7"; _wb_ram="$8"; _wb_cpus="$9"
	_wb_disk="${10:-40G}"
	${ELEVATE} truncate -s "${_wb_disk}" "${_wb_dir}/disk0.img"
	_wb_virtio="${VM_VIRTIO_ISO:-}"
	_wb_u_iso="${_wb_dir}/autounattend.iso"
	_wb_tmp="$(mktemp -d)"
	_vm_build_windows_unattend_iso "${_wb_name}" "${_wb_user}" "${_wb_ip}" "${_wb_gw}" "${_wb_tmp}/autounattend.iso"
	${ELEVATE} mv -f "${_wb_tmp}/autounattend.iso" "${_wb_u_iso}"
	rm -rf "${_wb_tmp}"
	cat <<- EOF | ${ELEVATE} tee "${_wb_dir}/${_wb_name}.conf" > "/dev/null"
		loader="uefi"
		graphics="yes"
		xhci_mouse="yes"
		cpu=${_wb_cpus}
		memory=${_wb_ram}
		bhyve_options="-w"
		network0_type="virtio-net"
		network0_switch="public"
		network0_mac="${_wb_mac}"
		disk0_type="virtio-blk"
		disk0_name="disk0.img"
		disk1_type="ahci-cd"
		disk1_name="${_wb_img}"
		disk1_dev="custom"
		disk2_type="ahci-cd"
		disk2_name="${_wb_virtio}"
		disk2_dev="custom"
		disk3_type="ahci-cd"
		disk3_name="autounattend.iso"
		utctime="no"
	EOF
	${ELEVATE} vm start "${_wb_name}"
	_ui_sub "Windows unattended em instalação no Bhyve (aguardando OpenSSH em ${_wb_ip})..."
	_wait_bhyve_ssh "${_wb_user}" "${_wb_ip}" 300 || true
	${ELEVATE} sed -i '' -e '/disk1_/d' -e '/disk2_/d' -e '/disk3_/d' "${_wb_dir}/${_wb_name}.conf" 2> "/dev/null" || true
	${ELEVATE} rm -f "${_wb_u_iso}" 2> "/dev/null" || true
}
