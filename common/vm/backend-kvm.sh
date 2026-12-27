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
. "${_setup_root}/common/vm/backend-kvm-openbsd.sh"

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
			_vm_kvm_create_openbsd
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
