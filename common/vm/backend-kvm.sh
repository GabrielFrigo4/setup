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
		if ! command -v virt-install > "/dev/null" 2>&1; then
			_ui_step "Instalando virt-install ausente no host..."
			if command -v dnf > "/dev/null" 2>&1; then
				${ELEVATE} dnf install -y virt-install
			elif command -v apt > "/dev/null" 2>&1; then
				${ELEVATE} apt update && ${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt install -y virtinst
			elif command -v pacman > "/dev/null" 2>&1; then
				${ELEVATE} pacman -S --noconfirm virt-install
			elif command -v apk > "/dev/null" 2>&1; then
				${ELEVATE} apk add virt-install
			elif command -v zypper > "/dev/null" 2>&1; then
				${ELEVATE} zypper install -y virt-install
			fi
		fi
		command -v virt-install > "/dev/null" 2>&1 || { _ui_err "virt-install não encontrado."; exit 1; }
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
			elif [ "${_guest_id}" != "wn" ]; then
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
			${ELEVATE} cp "${_img_path}" "${_disk_qcow}"
			${ELEVATE} qemu-img resize "${_disk_qcow}" "${_disk}" > "/dev/null"
			_ci_iso="${_pool_dir}/${_vm_name}-cidata.iso"
			_tmp_dir="$(mktemp -d)"
			_tmp_iso="${_tmp_dir}/cidata.iso"
			_vm_build_cidata_iso "${_guest_id}" "${_vm_name}" "${_vm_user}" "" "" "${_tmp_iso}"
			${ELEVATE} mv -f "${_tmp_iso}" "${_ci_iso}"
			rm -rf "${_tmp_dir}"
			_k_bus="virtio"
			[ "${_guest_id}" = "ix" ] && _k_bus="sata"
			_k_gfx="--graphics none --console pty,target_type=serial"
			[ "${VM_GUI:-0}" = "1" ] && _k_gfx="--graphics spice,listen=127.0.0.1 --video virtio --console pty,target_type=serial"
			# shellcheck disable=SC2086
			${ELEVATE} virt-install --connect "${_uri}" --name "${_vm_name}" \
				--memory "${_ram_mb}" --vcpus "${_cpus}" ${_mem_arg} --boot uefi \
				--disk "path=${_disk_qcow},format=qcow2,bus=${_k_bus}" \
				--disk "path=${_ci_iso},device=cdrom" \
				--network network=default,model=virtio \
				${_fs_arg} \
				--os-variant generic ${_k_gfx} \
				--import --noautoconsole
			_w=0
			_k_max=45
			[ "${_guest_id}" = "ix" ] && _k_max=150
			while [ "${_w}" -lt "${_k_max}" ]; do
				_k_ip="$(_virsh domifaddr "${_vm_name}" 2> "/dev/null" | awk '$3=="ipv4"{print $4}' | cut -d/ -f1 | head -n 1 || true)"
				if [ -n "${_k_ip}" ] && ssh -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "${_vm_user}@${_k_ip}" true > "/dev/null" 2>&1; then
					break
				fi
				sleep 2; _w=$((_w + 1))
			done
			_virsh change-media "${_vm_name}" sda --eject --config > "/dev/null" 2>&1 || true
			${ELEVATE} rm -f "${_ci_iso}" 2> "/dev/null" || true
		elif [ "${_guest_id}" = "ob" ]; then
			${ELEVATE} qemu-img create -f qcow2 "${_disk_qcow}" "${_disk}" > "/dev/null"
			_pubkey="$(_vm_find_ssh_pubkey)"
			_k_gw="$(ip -4 addr show virbr0 2> "/dev/null" | awk '/inet / {print $2; exit}' | cut -d/ -f1 || echo "192.168.122.1")"
			_pxe_dir="$(mktemp -d)"
			trap '_ob_pxe_server_stop' EXIT INT TERM
			_ob_prepare_pxe_dir "${_pxe_dir}" "${_img_path}" "${_vm_name}" "${_vm_user}" "${_pubkey}" "" "${_k_gw}" "dhcp"
			_ob_pxe_server_start "${_pxe_dir}" "${_k_gw}" "${_vm_ip}" "virbr0"
			_k_gfx="--graphics none --console pty,target_type=serial"
			[ "${VM_GUI:-0}" = "1" ] && _k_gfx="--graphics spice,listen=127.0.0.1 --video virtio --console pty,target_type=serial"
			# shellcheck disable=SC2086
			${ELEVATE} virt-install --connect "${_uri}" --name "${_vm_name}" \
				--memory "${_ram_mb}" --vcpus "${_cpus}" --boot uefi,hd,network \
				--disk "path=${_disk_qcow},format=qcow2,bus=virtio" \
				--network network=default,model=virtio \
				${_fs_arg} \
				--os-variant generic ${_k_gfx} \
				--import --noautoconsole
			_w=0
			while [ "${_w}" -lt 210 ]; do
				if [ -f "${_pxe_dir}/http.log" ] && grep -q '"GET /install\.conf' "${_pxe_dir}/http.log" 2> "/dev/null"; then
					sleep 2
					_ob_pxe_server_stop
				fi
				_k_ip="$(_virsh domifaddr "${_vm_name}" 2> "/dev/null" | awk '$3=="ipv4"{print $4}' | cut -d/ -f1 | head -n 1 || true)"
				if [ -n "${_k_ip}" ] && ssh -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "root@${_k_ip}" true > "/dev/null" 2>&1; then
					_ob_pxe_server_stop
					_vm_postboot_openbsd "${_vm_user}" "${_k_ip}" 22 || true
					break
				fi
				sleep 2; _w=$((_w + 1))
			done
			_ob_pxe_server_stop
			trap - EXIT INT TERM
		elif [ "${_guest_id}" = "wn" ]; then
			${ELEVATE} qemu-img create -f qcow2 "${_disk_qcow}" "${_disk}" > "/dev/null"
			_virtio_iso="${VM_VIRTIO_ISO:-}"
			_unattend_iso="${_pool_dir}/${_vm_name}-autounattend.iso"
			_tmp_dir="$(mktemp -d)"
			_vm_build_windows_unattend_iso "${_vm_name}" "${_vm_user}" "" "" "${_tmp_dir}/autounattend.iso"
			${ELEVATE} mv -f "${_tmp_dir}/autounattend.iso" "${_unattend_iso}"
			rm -rf "${_tmp_dir}"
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
			_k_gfx="--graphics none --console pty,target_type=serial"
			[ "${VM_GUI:-0}" = "1" ] && _k_gfx="--graphics spice,listen=127.0.0.1 --video virtio --console pty,target_type=serial"
			# shellcheck disable=SC2086
			${ELEVATE} virt-install --connect "${_uri}" --name "${_vm_name}" \
				--memory "${_ram_mb}" --vcpus "${_cpus}" --boot uefi \
				--disk "path=${_disk_qcow},format=qcow2,bus=virtio" \
				--network network=default,model=virtio \
				${_fs_arg} \
				--os-variant generic ${_k_gfx} \
				--import --noautoconsole
			_nb_tty="$(_virsh ttyconsole "${_vm_name}" 2> "/dev/null" | head -n 1 || true)"
			if [ -n "${_nb_tty}" ] && [ -e "${_nb_tty}" ]; then
				${ELEVATE} env PYTHONDONTWRITEBYTECODE=1 python3 -B "${_setup_root}/common/vm/netbsd-provision.py" \
					"${_nb_tty}" "${_vm_name}" "${_vm_user}" "$(_vm_find_ssh_pubkey)" "" "" 480 || true
			else
				_ui_warn "NetBSD iniciado no KVM sem PTY; conclua o 1o login em 'virsh console ${_vm_name}' se o SSH ainda nao estiver ativo."
			fi
		fi
		_ui_ok "VM '${_vm_name}' provisionada no KVM!"
		;;
	destroy)
		_force=0
		[ "${1:-}" = "--force" ] || [ "${1:-}" = "-f" ] && _force=1
		if [ "${_force}" -eq 0 ]; then
			printf "Remover VM KVM '%s' e discos? [s/N]: " "${_vm_name}"
			read -r _ans || _ans="n"
			case "${_ans}" in s|S|y|Y) ;; *) _ui_info "Cancelado."; exit 0 ;; esac
		fi
		_k_ip="$(_virsh domifaddr "${_vm_name}" 2> "/dev/null" | awk '$3=="ipv4"{print $4}' | cut -d/ -f1 | head -n 1 || true)"
		_virsh destroy "${_vm_name}" > "/dev/null" 2>&1 || true
		_virsh undefine "${_vm_name}" --nvram --snapshots-metadata --remove-all-storage 2> "/dev/null" || _virsh undefine "${_vm_name}" --remove-all-storage > "/dev/null" 2>&1 || _virsh undefine "${_vm_name}" > "/dev/null" 2>&1 || true
		${ELEVATE} rm -f "${_pool_dir}/${_vm_name}-cidata.iso" "${_pool_dir}/${_vm_name}.qcow2" 2> "/dev/null" || true
		[ -n "${_k_ip}" ] && _vm_clean_known_hosts "${_k_ip}"
		_ui_ok "VM '${_vm_name}' removida sem vestígios!"
		;;
	*)
		_ui_err "Ação desconhecida para backend-kvm.sh: ${_action}"
		exit 1
		;;
esac
