#!/usr/bin/env sh
# ----------------------------------------------------------------
# Backend: FreeBSD vm-bhyve Zero-Touch Lifecycle
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"
. "${_setup_root}/common/vm/openbsd-autoinstall.sh"
. "${_setup_root}/common/vm/windows-unattend.sh"

_vm_require_bare_metal "bhyve" || exit 1

_action="${1:-}"
_vm_name="${2:-}"
[ "$#" -ge 2 ] && shift 2 || { _ui_err "Uso: backend-bhyve.sh <create|destroy|snapshot> <nome> [args...]"; exit 1; }
case "${_vm_name}" in ""|.|..|*[!A-Za-z0-9._-]*) _ui_err "Nome de VM inválido: '${_vm_name}'."; exit 1 ;; esac

_raw_vm_dir="$(sysrc -qn vm_dir 2> "/dev/null" || true)"
_is_zfs=0
case "${_raw_vm_dir}" in zfs:*) _is_zfs=1 ;; esac
_zfs_root="${_raw_vm_dir#zfs:}"
_zfs_root="${_zfs_root#/}"
[ -n "${_zfs_root}" ] || _zfs_root="zroot/vm"
_vm_root="/${_zfs_root}"
[ -d "${_vm_root}" ] || _vm_root="/zroot/vm"

_wait_bhyve_ssh() {
	_w_user="$1"; _w_ip="$2"; _w_max="${3:-256}"; _w=0
	while [ "${_w}" -lt "${_w_max}" ]; do
		if nc -z -w 1 "${_w_ip}" 22 > "/dev/null" 2>&1 && ssh -x -o ForwardX11=no -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o GlobalKnownHostsFile=/dev/null -o LogLevel=ERROR "${_w_user}@${_w_ip}" true > "/dev/null" 2>&1; then return 0; fi
		if [ "${_w}" -ge 4 ] && [ -n "${_vm_name:-}" ] && [ ! -e "/dev/vmm/${_vm_name}" ]; then _ui_err "VM Bhyve '${_vm_name}' encerrou durante boot."; return 1; fi
		[ "${_w}" -gt 0 ] && [ $((_w % 8)) -eq 0 ] && _ui_sub "Aguardando SSH Bhyve (${_w_ip}) [$((_w * 2))s]..."
		sleep 2; _w=$((_w + 1))
	done
	return 1
}

_cleanup_incomplete_vm() {
	_ob_pxe_server_stop
	_ob_console_capture_stop
	if [ "${_create_ok:-0}" -eq 0 ] && [ -n "${_vm_name:-}" ]; then
		${ELEVATE} vm poweroff -f "${_vm_name}" > "/dev/null" 2>&1 || true
		[ -e "/dev/vmm/${_vm_name}" ] && ${ELEVATE} bhyvectl --destroy --vm="${_vm_name}" > "/dev/null" 2>&1 || true
		${ELEVATE} zfs destroy -r "${_zfs_root}/${_vm_name}" 2> "/dev/null" || ${ELEVATE} rm -rf "${_vm_root}/${_vm_name}" 2> "/dev/null" || true
	fi
}

case "${_action}" in
	create)
		_guest_id="$1"; _img_path="$2"; _vm_user="$3"; _vm_ip="$4"; _ram="$5"; _cpus="$6"; _disk="$7"
		_gw_ip="$(_vm_default_gw)"
		command -v vm > "/dev/null" 2>&1 || ${ELEVATE} sh "${_setup_root}/freebsd/container/bhyve.sh"
		if [ -f "${_vm_root}/${_vm_name}/${_vm_name}.conf" ]; then
			_ui_err "VM '${_vm_name}' já existe em ${_vm_root}/${_vm_name}. Use destroy antes."
			exit 1
		elif [ -d "${_vm_root}/${_vm_name}" ]; then
			_ui_warn "Limpando tentativa anterior incompleta em '${_vm_root}/${_vm_name}'..."
			${ELEVATE} zfs destroy -r "${_zfs_root}/${_vm_name}" 2> "/dev/null" || ${ELEVATE} rm -rf "${_vm_root}/${_vm_name}" 2> "/dev/null" || true
		fi
		_create_ok=0
		trap '_cleanup_incomplete_vm' EXIT INT TERM

		_vm_clean_known_hosts "${_vm_ip}"
		_exp_dir="${VM_SHARE_DIR:-${HOME:-}}"
		if [ "${_guest_id}" != "wn" ] && [ -n "${_exp_dir}" ] && [ "${_exp_dir}" != "/" ] && [ "${_exp_dir}" != "/root" ] && [ -d "${_exp_dir}" ]; then
			_exp_user="${USER:-$(id -un)}"
			if [ -f /etc/exports ] && grep -q "^${_exp_dir}[[:space:]]" /etc/exports 2> "/dev/null"; then
				if ! grep -q "^${_exp_dir}[[:space:]].*-network 192\\.168\\.8\\.0" /etc/exports 2> "/dev/null"; then
					${ELEVATE} sed -i '' "\|^${_exp_dir}[[:space:]]|c\\
${_exp_dir} -alldirs -mapall=${_exp_user} -network 192.168.8.0 -mask 255.255.255.0" /etc/exports 2> "/dev/null" || true
					${ELEVATE} service mountd reload > "/dev/null" 2>&1 || true
				fi
			elif [ -f /etc/exports ]; then
				printf '%s -alldirs -mapall=%s -network 192.168.8.0 -mask 255.255.255.0\n' "${_exp_dir}" "${_exp_user}" | ${ELEVATE} tee -a /etc/exports > "/dev/null" 2>&1 || true
				${ELEVATE} service mountd reload > "/dev/null" 2>&1 || true
			fi
		fi
		_ui_step "Criando VM '${_vm_name}' (${_guest_id}) no Bhyve..."
		if [ "${_is_zfs}" -eq 1 ] && command -v zfs > "/dev/null" 2>&1; then ${ELEVATE} zfs create "${_zfs_root}/${_vm_name}" 2> "/dev/null" || ${ELEVATE} mkdir -p "${_vm_root}/${_vm_name}"; else ${ELEVATE} mkdir -p "${_vm_root}/${_vm_name}"; fi
		_vm_dir="${_vm_root}/${_vm_name}"
		_disk_img="${_vm_dir}/disk0.img"
		_ip_oct="${_vm_ip##*.}"
		_vm_mac="$(printf '58:9c:fc:0a:08:%02x' "${_ip_oct:-10}")"

		if [ "${_guest_id}" = "lx" ] || [ "${_guest_id}" = "fb" ] || [ "${_guest_id}" = "ix" ]; then
			case "${_img_path}" in
				*.raw|*.img)
					${ELEVATE} cp "${_img_path}" "${_disk_img}"
					;;
				*)
					command -v qemu-img > "/dev/null" 2>&1 || ${ELEVATE} pkg install -y emulators/qemu
					${ELEVATE} qemu-img convert -f qcow2 -O raw "${_img_path}" "${_disk_img}"
					;;
			esac
			${ELEVATE} chmod 0600 "${_disk_img}"
			${ELEVATE} truncate -s "${_disk}" "${_disk_img}"
			_ci_iso="${_vm_dir}/cidata.iso"
			_tmp_dir="$(_vm_mktemp_dir)" || exit 1
			trap 'rm -rf "${_tmp_dir}" 2> "/dev/null" || true' EXIT INT TERM
			_tmp_iso="${_tmp_dir}/cidata.iso"
			_vm_build_cidata_iso "${_guest_id}" "${_vm_name}" "${_vm_user}" "${_vm_ip}" "${_gw_ip}" "${_tmp_iso}" "${_vm_mac}"
			${ELEVATE} mv -f "${_tmp_iso}" "${_ci_iso}"
			rm -rf "${_tmp_dir}"
			trap - EXIT INT TERM
			_d0_type="virtio-blk"
			[ "${_guest_id}" = "ix" ] && _d0_type="ahci-hd"
			cat <<- EOF | ${ELEVATE} tee "${_vm_dir}/${_vm_name}.conf" > "/dev/null"
				loader="uefi"
				cpu=${_cpus}
				memory=${_ram}
				bhyve_options="-w"
				network0_type="virtio-net"
				network0_switch="public"
				network0_mac="${_vm_mac}"
				disk0_type="${_d0_type}"
				disk0_name="disk0.img"
				disk1_type="ahci-cd"
				disk1_name="cidata.iso"
				utctime="yes"
			EOF
			[ "${VM_GUI:-0}" = "1" ] && printf 'graphics="yes"\nxhci_mouse="yes"\n' | ${ELEVATE} tee -a "${_vm_dir}/${_vm_name}.conf" > "/dev/null"
			${ELEVATE} vm start "${_vm_name}"
			_wait_max=240
			if ! _wait_bhyve_ssh "${_vm_user}" "${_vm_ip}" "${_wait_max}"; then
				_ui_err "VM Bhyve '${_vm_name}' (${_guest_id}) não respondeu via SSH em ${_vm_ip} dentro do tempo limite."
				exit 1
			fi
			if [ "${_guest_id}" = "ix" ]; then
				sleep 4
				_vm_clean_known_hosts "${_vm_ip}"
				_wait_bhyve_ssh "${_vm_user}" "${_vm_ip}" 30 || true
			fi
			if [ "${_guest_id}" != "ix" ]; then
				${ELEVATE} sed -i '' '/disk1_/d' "${_vm_dir}/${_vm_name}.conf" 2> "/dev/null" || true
				${ELEVATE} rm -f "${_ci_iso}" 2> "/dev/null" || true
			fi
		elif [ "${_guest_id}" = "ob" ]; then
			${ELEVATE} truncate -s "${_disk}" "${_disk_img}"
			cat <<- EOF | ${ELEVATE} tee "${_vm_dir}/${_vm_name}.conf" > "/dev/null"
				loader="uefi"
				cpu=${_cpus}
				memory=${_ram}
				bhyve_options="-w"
				network0_type="virtio-net"
				network0_switch="public"
				network0_mac="${_vm_mac}"
				disk0_type="virtio-blk"
				disk0_name="disk0.img"
				utctime="yes"
			EOF
			[ "${VM_GUI:-0}" = "1" ] && printf 'graphics="yes"\nxhci_mouse="yes"\n' | ${ELEVATE} tee -a "${_vm_dir}/${_vm_name}.conf" > "/dev/null"
			_pubkey="$(_vm_find_ssh_pubkey)"
			_ob_bhyve_autoinstall "${_vm_name}" "${_img_path}" "${_vm_user}" "${_pubkey}" "${_vm_ip}" "${_gw_ip}" || exit 1
		elif [ "${_guest_id}" = "wn" ]; then
			_vm_bhyve_create_windows "${_vm_dir}" "${_vm_name}" "${_img_path}" "${_vm_user}" "${_vm_ip}" "${_gw_ip}" "${_vm_mac}" "${_ram}" "${_cpus}" "${_disk}"
		elif [ "${_guest_id}" = "nb" ]; then
			${ELEVATE} cp "${_img_path}" "${_disk_img}"
			_pubkey="$(_vm_find_ssh_pubkey)"
			cat <<- EOF | ${ELEVATE} tee "${_vm_dir}/${_vm_name}.conf" > "/dev/null"
				loader="uefi"
				cpu=${_cpus}
				memory=${_ram}
				bhyve_options="-w"
				network0_type="virtio-net"
				network0_switch="public"
				network0_mac="${_vm_mac}"
				disk0_type="virtio-blk"
				disk0_name="disk0.img"
				utctime="yes"
			EOF
			[ "${VM_GUI:-0}" = "1" ] && printf 'graphics="yes"\nxhci_mouse="yes"\n' | ${ELEVATE} tee -a "${_vm_dir}/${_vm_name}.conf" > "/dev/null"
			if _vm_provision_netbsd_offline "${_disk_img}" "${_vm_user}" "${_pubkey}" "${_vm_ip}" "${_gw_ip}"; then
				${ELEVATE} truncate -s "${_disk}" "${_disk_img}"
				_ui_sub "NetBSD provisionado offline via UFS (zero PTY); iniciando VM..."
				${ELEVATE} vm start "${_vm_name}"
				if ! _wait_bhyve_ssh "${_vm_user}" "${_vm_ip}" 240 && ! _wait_bhyve_ssh "root" "${_vm_ip}" 240; then
					_ui_err "NetBSD não respondeu via SSH em ${_vm_ip} após provisionamento offline."
					exit 1
				fi
			else
				_ui_sub "Provisionando NetBSD via console serial (aguarde resize_root e SSH em ${_vm_ip})..."
				${ELEVATE} truncate -s "${_disk}" "${_disk_img}"
				${ELEVATE} env PYTHONDONTWRITEBYTECODE=1 python3 -B "${_setup_root}/common/vm/netbsd-provision.py" \
					"/dev/nmdm-${_vm_name}.1B" "${_vm_name}" "${_vm_user}" "${_pubkey}" "${_vm_ip}" "${_gw_ip}" 480 &
				_nb_prov_pid=$!
				sleep 1
				${ELEVATE} vm start "${_vm_name}"
				if ! wait "${_nb_prov_pid}"; then
					_ui_err "Provisionamento serial do NetBSD falhou."
					exit 1
				fi
				if ! _wait_bhyve_ssh "${_vm_user}" "${_vm_ip}" 240; then
					_ui_err "NetBSD não respondeu via SSH em ${_vm_ip} após provisionamento."
					exit 1
				fi
			fi
		fi
		_create_ok=1
		trap - EXIT INT TERM
		_ui_ok "VM '${_vm_name}' provisionada no Bhyve (${_vm_ip})!"
		;;
	destroy)
		_force=0; _clean_ip=""
		while [ "$#" -gt 0 ]; do
			case "$1" in
				--force|-f) _force=1; shift ;;
				--ip)       [ "$#" -ge 2 ] || exit 1; _clean_ip="$2"; shift 2 ;;
				*)          shift ;;
			esac
		done
		if [ "${_force}" -eq 0 ] && ! _ui_confirm "Remover VM Bhyve '${_vm_name}' e disco?"; then
			_ui_info "Cancelado."; exit 0
		fi
		${ELEVATE} vm stop "${_vm_name}" > "/dev/null" 2>&1 || true
		${ELEVATE} vm poweroff -f "${_vm_name}" > "/dev/null" 2>&1 || true
		[ -e "/dev/vmm/${_vm_name}" ] && ${ELEVATE} bhyvectl --destroy --vm="${_vm_name}" > "/dev/null" 2>&1 || true
		${ELEVATE} rm -f "${_vm_root}/${_vm_name}/run.lock" 2> "/dev/null" || true
		sleep 1
		${ELEVATE} vm destroy -f "${_vm_name}" > "/dev/null" 2>&1 || printf 'y\n' | ${ELEVATE} vm destroy "${_vm_name}" > "/dev/null" 2>&1 || true
		[ "${_is_zfs}" -eq 1 ] && command -v zfs > "/dev/null" 2>&1 && zfs list -H -o name "${_zfs_root}/${_vm_name}" > "/dev/null" 2>&1 && ${ELEVATE} zfs destroy -r "${_zfs_root}/${_vm_name}" 2> "/dev/null" || true
		[ -d "${_vm_root}/${_vm_name}" ] && ${ELEVATE} rm -rf "${_vm_root}/${_vm_name}" 2> "/dev/null" || true
		[ -z "${_clean_ip}" ] && _clean_ip="$(_vm_state_read "${_vm_name}" "VM_IP")"
		if [ -z "${_clean_ip}" ]; then
			case "${_vm_name}" in
				debian|devuan|rocky|almalinux|fedora|alpine|arch|artix|gentoo|void|chimera) _clean_ip="$(_vm_default_ip lx)" ;; freebsd|FreeBSD) _clean_ip="$(_vm_default_ip fb)" ;;
				openbsd|OpenBSD) _clean_ip="$(_vm_default_ip ob)" ;; netbsd|NetBSD) _clean_ip="$(_vm_default_ip nb)" ;;
				omnios|OmniOS) _clean_ip="$(_vm_default_ip ix)" ;; windows|Windows) _clean_ip="$(_vm_default_ip wn)" ;;
				macos|macOS) _clean_ip="$(_vm_default_ip mx)" ;;
			esac
		fi
		[ -n "${_clean_ip}" ] && _vm_clean_known_hosts "${_clean_ip}"
		_vm_state_delete "${_vm_name}"
		_ui_ok "VM '${_vm_name}' removida sem vestígios!"
		;;
	snapshot)
		_snap="${1:-snap-$(date +%Y%m%d-%H%M%S)}"
		_ds="$(zfs list -H -o name "${_vm_root}/${_vm_name}" 2> "/dev/null" || zfs list -H -o name "${_vm_root}" 2> "/dev/null" || true)"
		[ -n "${_ds}" ] || { _ui_err "Dataset ZFS não encontrado para '${_vm_name}'."; exit 1; }
		${ELEVATE} zfs snapshot "${_ds}@${_snap}"
		_ui_ok "Snapshot ZFS criado: ${_ds}@${_snap}"
		;;
	*)
		_ui_err "Ação desconhecida para backend-bhyve.sh: ${_action}"
		exit 1
		;;
esac
