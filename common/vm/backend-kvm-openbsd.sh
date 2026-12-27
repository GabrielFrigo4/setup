#!/usr/bin/env sh
# ----------------------------------------------------------------
# Helper: KVM OpenBSD PXE/TFTP Autoinstall Lifecycle
# ----------------------------------------------------------------
set -eu

_vm_kvm_create_openbsd() {
	${ELEVATE} qemu-img create -f qcow2 "${_disk_qcow}" "${_disk}" > "/dev/null"
	_pubkey="$(_vm_find_ssh_pubkey)"
	_pxe_id="$$"
	_pxe_net="ob-pxe-${_pxe_id}"
	_pxe_br="obpxe$((_pxe_id % 100))"
	_pxe_oct="$((200 + (_pxe_id % 40)))"
	_k_gw="192.168.${_pxe_oct}.1"
	_pxe_root="/var/lib/tftpboot"
	_pxe_dir="${_pxe_root}/${_pxe_net}"
	_pxe_xml="/tmp/${_pxe_net}.xml"
	${ELEVATE} mkdir -p "${_pxe_dir}"
	${ELEVATE} chmod 0755 "${_pxe_root}" "${_pxe_dir}"
	${ELEVATE} chown "$(id -u):$(id -g)" "${_pxe_dir}"
	_ob_fw_added=0; _ob_install_ok=0
	_ob_kvm_cleanup() {
		if [ "${_ob_install_ok:-0}" = "0" ] && [ -s "${_pxe_dir}/http.log" ]; then _ui_warn "Últimas requisições HTTP do autoinstall(8):"; tail -n 8 "${_pxe_dir}/http.log" >&2 || true; fi
		[ -f "${_pxe_dir}/http.pid" ] && ${ELEVATE} kill "$(cat "${_pxe_dir}/http.pid" 2> "/dev/null" || true)" 2> "/dev/null" || true
		_virsh net-destroy "${_pxe_net}" > "/dev/null" 2>&1 || true
		if [ "${_ob_fw_added:-0}" = "1" ] && command -v firewall-cmd > "/dev/null" 2>&1; then
			${ELEVATE} firewall-cmd --zone=libvirt --remove-service=http > "/dev/null" 2>&1 || true
		fi
		_vm_kvm_net_cleanup "${_pxe_br}"
		${ELEVATE} rm -rf "${_pxe_dir}" "${_pxe_xml}" 2> "/dev/null" || true
	}
	trap '_ob_kvm_cleanup' EXIT INT TERM
	_ob_prepare_pxe_dir "${_pxe_dir}" "${_img_path}" "${_vm_name}" "${_vm_user}" "${_pubkey}" "" "${_k_gw}" "dhcp"
	${ELEVATE} chmod -R a+rX "${_pxe_dir}"
	if command -v restorecon > "/dev/null" 2>&1; then
		${ELEVATE} restorecon -R "${_pxe_root}" > "/dev/null" 2>&1 || true
	elif command -v chcon > "/dev/null" 2>&1; then
		${ELEVATE} chcon -R -t public_content_t "${_pxe_dir}/tftp" 2> "/dev/null" || true
	fi
	cat <<- XMLEOF >| "${_pxe_xml}"
		<network>
		  <name>${_pxe_net}</name>
		  <forward mode='nat'/>
		  <bridge name='${_pxe_br}' stp='off' delay='0'/>
		  <ip address='${_k_gw}' netmask='255.255.255.0'>
		    <tftp root='${_pxe_dir}/tftp'/>
		    <dhcp>
		      <range start='192.168.${_pxe_oct}.10' end='192.168.${_pxe_oct}.50'/>
		      <bootp file='auto_install' server='${_k_gw}'/>
		    </dhcp>
		  </ip>
		</network>
	XMLEOF
	_virsh net-create "${_pxe_xml}" > "/dev/null"
	_vm_kvm_docker_compat "${_pxe_br}"
	if command -v firewall-cmd > "/dev/null" 2>&1 && ${ELEVATE} firewall-cmd --state > "/dev/null" 2>&1; then
		if ! ${ELEVATE} firewall-cmd --zone=libvirt --query-service=http > "/dev/null" 2>&1; then
			if ${ELEVATE} firewall-cmd --zone=libvirt --add-service=http > "/dev/null" 2>&1; then _ob_fw_added=1
			else _ui_warn "firewalld não liberou HTTP na zona libvirt; autoinstall(8) pode falhar."; fi
		fi
	fi
	_ob_hport=80
	_ob_gfwd=""
	if [ "$(id -u)" -ne 0 ] && [ -z "${ELEVATE:-}" ]; then
		_ob_hport="$(python3 -B -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
		_ob_gfwd="--qemu-commandline=-netdev user,id=obhttp,guestfwd=tcp:${_k_gw}:80-cmd:nc 127.0.0.1 ${_ob_hport}"
		_ob_hbind="127.0.0.1"
	else
		_ob_hbind="${_k_gw}"
	fi
	${ELEVATE} sh -c 'echo $$ > "$1"; exec env PYTHONDONTWRITEBYTECODE=1 python3 -B -m http.server "$4" --bind "$2" --directory "$3"' \
		_ "${_pxe_dir}/http.pid" "${_ob_hbind}" "${_pxe_dir}/http" "${_ob_hport}" > "${_pxe_dir}/http.log" 2>&1 &
	sleep 1
	_ob_hpid="$(cat "${_pxe_dir}/http.pid" 2> "/dev/null" || true)"
	[ -n "${_ob_hpid}" ] && ${ELEVATE} kill -0 "${_ob_hpid}" 2> "/dev/null" || { _ui_err "Servidor HTTP do OpenBSD autoinstall(8) falhou em ${_ob_hbind}:${_ob_hport}."; exit 1; }
	_k_gfx="--graphics none --video none --console pty,target_type=serial"
	[ "${VM_GUI:-0}" = "1" ] && _k_gfx="--graphics spice,listen=127.0.0.1 --video virtio --console pty,target_type=serial"
	# shellcheck disable=SC2086
	${ELEVATE} virt-install --connect "${_uri}" --name "${_vm_name}" \
		--machine q35 --memory "${_ram_mb}" --vcpus "${_cpus}" --boot "$(_vm_kvm_boot_arg "${_guest_id}"),hd,network" \
		--disk "path=${_disk_qcow},format=qcow2,bus=virtio" \
		--network "network=${_pxe_net},model=virtio" \
		${_fs_arg} \
		${_ob_gfwd:+"${_ob_gfwd}"} \
		--os-variant "$(_vm_kvm_os_variant "${_guest_id}")" ${_k_gfx} \
		--import --noautoconsole
	_ob_kvm_wait_install "${_vm_name}" "${_pxe_dir}" "$(( (${SETUP_OB_TIMEOUT:-900} + 1) / 2 ))" || exit 1
	_ob_install_ok=1
	_ob_pxe_ip="${_KVM_SSH_IP}"
	_vm_postboot_openbsd "${_vm_user}" "${_ob_pxe_ip}" 22 || true
	_ob_mac="$(_virsh domiflist "${_vm_name}" 2> "/dev/null" | awk -v n="${_pxe_net}" '$3==n{print $5; exit}' || true)"
	if [ -n "${_ob_mac}" ]; then
		ssh -x -o ForwardX11=no -o BatchMode=yes -o ConnectTimeout=2 -o ServerAliveInterval=2 -o ServerAliveCountMax=2 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o GlobalKnownHostsFile=/dev/null -o LogLevel=ERROR "root@${_ob_pxe_ip}" 'shutdown -hp now' > "/dev/null" 2>&1 \
			|| _virsh shutdown "${_vm_name}" > "/dev/null" 2>&1 || true
		if ! _vm_kvm_wait_shutoff "${_vm_name}" 30; then
			_virsh destroy "${_vm_name}" > "/dev/null" 2>&1 || true
		fi
		_vm_clean_known_hosts "${_ob_pxe_ip}"
		_virsh detach-interface "${_vm_name}" network --mac "${_ob_mac}" --config > "/dev/null" 2>&1 || true
		_virsh attach-interface "${_vm_name}" network default --model virtio --mac "${_ob_mac}" --config > "/dev/null" 2>&1 || true
		_virsh start "${_vm_name}" > "/dev/null" 2>&1 || true
		if ! _vm_kvm_wait_ssh "${_vm_name}" "${_vm_user}" 45; then
			_ui_err "OpenBSD '${_vm_name}' não respondeu via SSH na rede 'default' após a troca de interface."
			exit 1
		fi
	fi
	_ob_kvm_cleanup
	trap - EXIT INT TERM
}
