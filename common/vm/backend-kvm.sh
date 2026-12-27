#!/usr/bin/env sh
# ----------------------------------------------------------------
# Backend: Linux KVM / Libvirt Zero-Touch Lifecycle
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"
. "${_setup_root}/common/vm/openbsd-autoinstall.sh"
. "${_setup_root}/common/vm/windows-unattend.sh"

_vm_require_bare_metal "kvm" || exit 1

_action="${1:-}"
_vm_name="${2:-}"
[ "$#" -ge 2 ] && shift 2 || { _ui_err "Uso: backend-kvm.sh <create|destroy> <nome> [args...]"; exit 1; }
_uri="${LIBVIRT_DEFAULT_URI:-qemu:///system}"
_pool_dir="${KVM_POOL_DIR:-/var/lib/libvirt/images}"

_virsh() {
	_vm_virsh "$@"
}

case "${_action}" in
	create)
		_guest_id="$1"; _img_path="$2"; _vm_user="$3"; _vm_ip="$4"; _ram="$5"; _cpus="$6"; _disk="$7"
		_ram_mb="$(echo "${_ram}" | awk '/[gG]$/{printf "%d", $1*1024; exit} /[mM]$/{printf "%d", $1; exit} {print 2048}')"
		_vm_kvm_ensure_virtinst || exit 1
		_vm_kvm_docker_compat
		if _virsh dominfo "${_vm_name}" > "/dev/null" 2>&1; then
			_ui_err "VM '${_vm_name}' já existe no libvirt. Use destroy antes."
			exit 1
		fi

		_disk_qcow="${_pool_dir}/${_vm_name}.qcow2"
		_share_src="${VM_SHARE_DIR:-${HOME:-}}"
		_fs_arg=""
		_mem_arg=""
		if [ -n "${_share_src}" ] && [ -d "${_share_src}" ]; then
			if [ "${_guest_id}" = "lx" ] && { command -v virtiofsd > "/dev/null" 2>&1 || [ -x /usr/libexec/virtiofsd ] || [ -x /usr/lib/qemu/virtiofsd ]; }; then
				_mem_arg="--memorybacking source.type=memfd,access.mode=shared"
				_fs_arg="--filesystem type=mount,driver.type=virtiofs,source=${_share_src},target=hosthome"
			elif [ "${_guest_id}" = "lx" ] || [ "${_guest_id}" = "fb" ]; then
				_can_9p=1
				for _qu in qemu libvirt-qemu; do
					if id -u "${_qu}" > "/dev/null" 2>&1; then
						${ELEVATE} su -s /bin/sh "${_qu}" -c "test -r '${_share_src}' && test -x '${_share_src}'" > "/dev/null" 2>&1 || _can_9p=0
						break
					fi
				done
				if command -v getenforce > "/dev/null" 2>&1 && [ "$(getenforce 2> "/dev/null" || true)" = "Enforcing" ]; then
					_can_9p=0
				fi
				if [ "${_can_9p}" -eq 1 ]; then
					_fs_arg="--filesystem type=mount,accessmode=mapped,source=${_share_src},target=hosthome"
				else
					_ui_warn "Share 9p ignorado: '${_share_src}' sem permissão de leitura para QEMU/SELinux."
				fi
			fi
		fi
		_ui_step "Criando VM '${_vm_name}' (${_guest_id}) no KVM..."
		${ELEVATE} mkdir -p "${_pool_dir}"

		if [ "${_guest_id}" = "lx" ] || [ "${_guest_id}" = "fb" ] || [ "${_guest_id}" = "ix" ]; then
			_k_iso_arg=""
			_k_import_arg="--import"
			case "${_img_path}" in
				*.iso)
					${ELEVATE} qemu-img create -f qcow2 "${_disk_qcow}" "${_disk}" > "/dev/null"
					_k_iso_arg="--cdrom ${_img_path}"
					_k_import_arg=""
					;;
				*)
					${ELEVATE} cp "${_img_path}" "${_disk_qcow}"
					${ELEVATE} qemu-img resize "${_disk_qcow}" "${_disk}" > "/dev/null"
					;;
			esac
			_ci_iso="${_pool_dir}/${_vm_name}-cidata.iso"
			_tmp_dir="$(_vm_mktemp_dir)" || exit 1; trap 'rm -rf "${_tmp_dir}" 2> "/dev/null" || true' EXIT INT TERM
			_tmp_iso="${_tmp_dir}/cidata.iso"
			_vm_build_cidata_iso "${_guest_id}" "${_vm_name}" "${_vm_user}" "" "" "${_tmp_iso}"
			${ELEVATE} install -m 0644 "${_tmp_iso}" "${_ci_iso}"
			command -v restorecon > "/dev/null" 2>&1 && ${ELEVATE} restorecon "${_ci_iso}" > "/dev/null" 2>&1 || true
			rm -rf "${_tmp_dir}"; trap - EXIT INT TERM
			_k_bus="virtio"
			[ "${_guest_id}" = "ix" ] && _k_bus="sata"
			_k_gfx="--graphics none --video none --console pty,target_type=serial"
			[ "${VM_GUI:-0}" = "1" ] && _k_gfx="--graphics spice,listen=127.0.0.1 --video virtio --console pty,target_type=serial"
			_k_cpu=""
			[ "${_guest_id}" = "lx" ] && _k_cpu="--cpu host-model"
			# shellcheck disable=SC2086
			${ELEVATE} virt-install --connect "${_uri}" --name "${_vm_name}" \
				--machine q35 ${_k_cpu} --memory "${_ram_mb}" --vcpus "${_cpus}" ${_mem_arg} --boot "$(_vm_kvm_boot_arg "${_guest_id}")" \
				--disk "path=${_disk_qcow},format=qcow2,bus=${_k_bus}" \
				${_k_iso_arg} \
				--disk "path=${_ci_iso},device=cdrom,bus=sata" \
				--network network=default,model=virtio \
				${_fs_arg} \
				--os-variant "$(_vm_kvm_os_variant "${_guest_id}")" ${_k_gfx} \
				${_k_import_arg} --noautoconsole
			_k_max=45
			[ "${_guest_id}" = "ix" ] && _k_max=150
			if ! _vm_kvm_wait_ssh "${_vm_name}" "${_vm_user}" "${_k_max}"; then
				_ui_warn "SSH de '${_vm_name}' (${_guest_id}) não respondeu dentro do tempo limite; confira 'virsh console ${_vm_name}'."
			fi
			_cd_tgt="$(_virsh domblklist "${_vm_name}" --details 2> "/dev/null" | awk '$2=="cdrom"{print $3; exit}' || true)"
			_virsh change-media "${_vm_name}" "${_cd_tgt:-sda}" --eject --config > "/dev/null" 2>&1 || true
			${ELEVATE} rm -f "${_ci_iso}" 2> "/dev/null" || true
		elif [ "${_guest_id}" = "ob" ]; then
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
		elif [ "${_guest_id}" = "wn" ]; then
			${ELEVATE} qemu-img create -f qcow2 "${_disk_qcow}" "${_disk}" > "/dev/null"
			_virtio_iso="${VM_VIRTIO_ISO:-}"
			_unattend_iso="${_pool_dir}/${_vm_name}-autounattend.iso"
			_tmp_dir="$(_vm_mktemp_dir)" || exit 1; trap 'rm -rf "${_tmp_dir}" 2> "/dev/null" || true' EXIT INT TERM
			_vm_build_windows_unattend_iso "${_vm_name}" "${_vm_user}" "" "" "${_tmp_dir}/autounattend.iso"
			${ELEVATE} install -m 0644 "${_tmp_dir}/autounattend.iso" "${_unattend_iso}"
			command -v restorecon > "/dev/null" 2>&1 && ${ELEVATE} restorecon "${_unattend_iso}" > "/dev/null" 2>&1 || true
			rm -rf "${_tmp_dir}"; trap - EXIT INT TERM
			_cd_virtio=""
			[ -n "${_virtio_iso}" ] && _cd_virtio="--disk path=${_virtio_iso},device=cdrom,readonly=on"
			# shellcheck disable=SC2086
			${ELEVATE} virt-install --connect "${_uri}" --name "${_vm_name}" \
				--memory "${_ram_mb}" --vcpus "${_cpus}" --boot uefi \
				--disk "path=${_disk_qcow},format=qcow2,bus=virtio" \
				--disk "path=${_img_path},device=cdrom,readonly=on" \
				${_cd_virtio} \
				--disk "path=${_unattend_iso},device=cdrom,readonly=on" \
				--network network=default,model=virtio \
				--os-variant win11 --graphics vnc --noautoconsole
			_ui_sub "Windows unattended em instalação no KVM (conecte via SSH após conclusão)..."
		else
			${ELEVATE} qemu-img convert -f raw -O qcow2 "${_img_path}" "${_disk_qcow}"
			${ELEVATE} qemu-img resize "${_disk_qcow}" "${_disk}" > "/dev/null"
			_k_gfx="--graphics none --video none --console pty,target_type=serial"
			[ "${VM_GUI:-0}" = "1" ] && _k_gfx="--graphics spice,listen=127.0.0.1 --video virtio --console pty,target_type=serial"
			# shellcheck disable=SC2086
			${ELEVATE} virt-install --connect "${_uri}" --name "${_vm_name}" \
				--machine q35 --memory "${_ram_mb}" --vcpus "${_cpus}" --boot "$(_vm_kvm_boot_arg "${_guest_id}")" \
				--disk "path=${_disk_qcow},format=qcow2,bus=virtio" --network network=default,model=virtio \
				--tpm none --memballoon none --clock hpet_present=yes --controller type=usb,model=none ${_fs_arg} \
				--os-variant "$(_vm_kvm_os_variant "${_guest_id}")" ${_k_gfx} --import --print-xml \
				| _virsh define /dev/stdin > "/dev/null"
			_virsh start --paused "${_vm_name}" > "/dev/null"
			_nb_tty="$(_virsh ttyconsole "${_vm_name}" 2> "/dev/null" | head -n 1 || true)"
			if [ -n "${_nb_tty}" ] && [ -e "${_nb_tty}" ]; then
				${ELEVATE} env PYTHONDONTWRITEBYTECODE=1 python3 -B "${_setup_root}/common/vm/netbsd-provision.py" "${_nb_tty}" "${_vm_name}" "${_vm_user}" "$(_vm_find_ssh_pubkey)" "" "" 480 &
				_nb_pid=$!; sleep 0.3; _virsh resume "${_vm_name}" > "/dev/null"
				wait "${_nb_pid}" || { _ui_err "Provisionamento NetBSD falhou em '${_vm_name}'."; exit 1; }
			else
				_virsh resume "${_vm_name}" > "/dev/null"; _ui_warn "NetBSD iniciado no KVM sem PTY; conclua o 1o login em 'virsh console ${_vm_name}'."
			fi
		fi
		_ui_ok "VM '${_vm_name}' provisionada no KVM!"
		;;
	destroy)
		_force=0
		[ "${1:-}" = "--force" ] || [ "${1:-}" = "-f" ] && _force=1
		if [ "${_force}" -eq 0 ] && ! _ui_confirm "Remover VM KVM '${_vm_name}' e discos?"; then
			_ui_info "Cancelado."; exit 0
		fi
		_k_ip="$(_virsh domifaddr "${_vm_name}" 2> "/dev/null" | awk '$3=="ipv4"{print $4}' | cut -d/ -f1 | head -n 1 || true)"
		_virsh destroy "${_vm_name}" > "/dev/null" 2>&1 || true
		_virsh undefine "${_vm_name}" --nvram --snapshots-metadata --remove-all-storage 2> "/dev/null" || _virsh undefine "${_vm_name}" --remove-all-storage > "/dev/null" 2>&1 || _virsh undefine "${_vm_name}" > "/dev/null" 2>&1 || true
		${ELEVATE} rm -f "${_pool_dir}/${_vm_name}-cidata.iso" "${_pool_dir}/${_vm_name}-autounattend.iso" "${_pool_dir}/${_vm_name}.qcow2" 2> "/dev/null" || true
		[ -n "${_k_ip}" ] && _vm_clean_known_hosts "${_k_ip}"
		_vm_state_delete "${_vm_name}"
		_ui_ok "VM '${_vm_name}' removida sem vestígios!"
		;;
	*)
		_ui_err "Ação desconhecida para backend-kvm.sh: ${_action}"
		exit 1
		;;
esac
