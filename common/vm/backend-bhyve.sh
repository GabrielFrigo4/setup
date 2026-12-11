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

_vm_require_bare_metal "bhyve" || exit 1

_action="${1:-}"
_vm_name="${2:-}"
[ "$#" -ge 2 ] && shift 2 || { _ui_err "Uso: backend-bhyve.sh <create|destroy|snapshot> <nome> [args...]"; exit 1; }

_raw_vm_dir="$(sysrc -qn vm_dir 2> "/dev/null" || true)"
_is_zfs=0
case "${_raw_vm_dir}" in zfs:*) _is_zfs=1 ;; esac
_zfs_root="${_raw_vm_dir#zfs:}"
_zfs_root="${_zfs_root#/}"
[ -n "${_zfs_root}" ] || _zfs_root="zroot/vm"
_vm_root="/${_zfs_root}"
[ -d "${_vm_root}" ] || _vm_root="/zroot/vm"

_wait_bhyve_ssh() {
	_w_user="$1"; _w_ip="$2"; _w=0
	while [ "${_w}" -lt 60 ]; do
		if nc -z -w 1 "${_w_ip}" 22 > "/dev/null" 2>&1; then
			if ssh -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "${_w_user}@${_w_ip}" true > "/dev/null" 2>&1; then
				return 0
			fi
		fi
		sleep 2; _w=$((_w + 1))
	done
	return 1
}

case "${_action}" in
	create)
		_guest_id="$1"; _img_path="$2"; _vm_user="$3"; _vm_ip="$4"; _ram="$5"; _cpus="$6"; _disk="$7"
		_gw_ip="$(_vm_default_gw)"
		command -v vm > "/dev/null" 2>&1 || ${ELEVATE} sh "${_setup_root}/freebsd/container/bhyve.sh"
		if [ -d "${_vm_root}/${_vm_name}" ]; then
			_ui_err "VM '${_vm_name}' já existe em ${_vm_root}/${_vm_name}. Use destroy antes."
			exit 1
		fi

		_vm_clean_known_hosts "${_vm_ip}"
		_exp_dir="${VM_SHARE_DIR:-${HOME:-}}"
		if [ -n "${_exp_dir}" ] && [ "${_exp_dir}" != "/" ] && [ "${_exp_dir}" != "/root" ] && [ -d "${_exp_dir}" ]; then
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
		if [ "${_is_zfs}" -eq 1 ] && command -v zfs > "/dev/null" 2>&1; then
			${ELEVATE} zfs create "${_zfs_root}/${_vm_name}" 2> "/dev/null" || ${ELEVATE} mkdir -p "${_vm_root}/${_vm_name}"
		else
			${ELEVATE} mkdir -p "${_vm_root}/${_vm_name}"
		fi
		_vm_dir="${_vm_root}/${_vm_name}"
		_disk_img="${_vm_dir}/disk0.img"

		if [ "${_guest_id}" = "lx" ] || [ "${_guest_id}" = "fb" ] || [ "${_guest_id}" = "il" ]; then
			case "${_img_path}" in
				*.raw|*.img)
					${ELEVATE} cp "${_img_path}" "${_disk_img}"
					;;
				*)
					command -v qemu-img > "/dev/null" 2>&1 || ${ELEVATE} pkg install -y qemu-tools || ${ELEVATE} pkg install -y qemu
					${ELEVATE} qemu-img convert -f qcow2 -O raw "${_img_path}" "${_disk_img}"
					;;
			esac
			${ELEVATE} chmod 0600 "${_disk_img}"
			${ELEVATE} truncate -s "${_disk}" "${_disk_img}"
			_ci_iso="${_vm_dir}/cidata.iso"
			_tmp_dir="$(mktemp -d)"
			_tmp_iso="${_tmp_dir}/cidata.iso"
			_vm_build_cidata_iso "${_guest_id}" "${_vm_name}" "${_vm_user}" "${_vm_ip}" "${_gw_ip}" "${_tmp_iso}"
			${ELEVATE} mv -f "${_tmp_iso}" "${_ci_iso}"
			rm -rf "${_tmp_dir}"
			_ci_type="ahci-cd"
			cat <<- EOF | ${ELEVATE} tee "${_vm_dir}/${_vm_name}.conf" > "/dev/null"
				loader="uefi"
				cpu=${_cpus}
				memory=${_ram}
				bhyve_options="-w"
				network0_type="virtio-net"
				network0_switch="public"
				disk0_type="virtio-blk"
				disk0_name="disk0.img"
				disk1_type="${_ci_type}"
				disk1_name="cidata.iso"
				utctime="yes"
			EOF
			${ELEVATE} vm start "${_vm_name}"
			_wait_bhyve_ssh "${_vm_user}" "${_vm_ip}" || true
			${ELEVATE} sed -i '' '/disk1_/d' "${_vm_dir}/${_vm_name}.conf" 2> "/dev/null" || true
			${ELEVATE} rm -f "${_ci_iso}" 2> "/dev/null" || true
		elif [ "${_guest_id}" = "ob" ]; then
			${ELEVATE} truncate -s "${_disk}" "${_disk_img}"
			${ELEVATE} cp "${_img_path}" "${_vm_dir}/install.img"
			cat <<- EOF | ${ELEVATE} tee "${_vm_dir}/${_vm_name}.conf" > "/dev/null"
				loader="uefi"
				cpu=${_cpus}
				memory=${_ram}
				bhyve_options="-w"
				network0_type="virtio-net"
				network0_switch="public"
				disk0_type="virtio-blk"
				disk0_name="disk0.img"
				disk1_type="virtio-blk"
				disk1_name="install.img"
				utctime="yes"
			EOF
			_pubkey="$(_vm_find_ssh_pubkey)"
			${ELEVATE} env PYTHONDONTWRITEBYTECODE=1 python3 "${_setup_root}/common/vm/serial-provision.py" \
				--guest ob --user "${_vm_user}" --pubkey "${_pubkey}" --ip "${_vm_ip}" --gw "${_gw_ip}" -- \
				vm console -w "${_vm_name}" &
			_spid=$!
			${ELEVATE} vm start "${_vm_name}"
			if ! wait "${_spid}"; then
				${ELEVATE} vm poweroff -f "${_vm_name}" > "/dev/null" 2>&1 || true
				[ -e "/dev/vmm/${_vm_name}" ] && ${ELEVATE} bhyvectl --destroy --vm="${_vm_name}" > "/dev/null" 2>&1 || true
				${ELEVATE} rm -f "${_vm_dir}/run.lock" 2> "/dev/null" || true
				_ui_err "Provisionamento serial da VM '${_vm_name}' (${_guest_id}) falhou."
				exit 1
			fi
			${ELEVATE} vm stop "${_vm_name}" > "/dev/null" 2>&1 || true
			_w=0
			while [ -e "/dev/vmm/${_vm_name}" ] && [ "${_w}" -lt 15 ]; do
				sleep 1; _w=$((_w + 1))
			done
			[ -e "/dev/vmm/${_vm_name}" ] && ${ELEVATE} vm poweroff -f "${_vm_name}" > "/dev/null" 2>&1 || true
			[ -e "/dev/vmm/${_vm_name}" ] && ${ELEVATE} bhyvectl --destroy --vm="${_vm_name}" > "/dev/null" 2>&1 || true
			${ELEVATE} rm -f "${_vm_dir}/run.lock" 2> "/dev/null" || true
			${ELEVATE} sed -i '' '/disk1_/d' "${_vm_dir}/${_vm_name}.conf"
			${ELEVATE} rm -f "${_vm_dir}/install.img"
			${ELEVATE} vm start "${_vm_name}"
			if _wait_bhyve_ssh "root" "${_vm_ip}"; then
				ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new "root@${_vm_ip}" 					"printf 'permit nopass %s as root\n' '${_vm_user}' > /etc/doas.conf && chmod 0400 /etc/doas.conf && (grep -q '^AcceptEnv HOST_OS' /etc/ssh/sshd_config || printf 'AcceptEnv HOST_OS LC_RAW_TTY\n' >> /etc/ssh/sshd_config) && rcctl restart sshd" > "/dev/null" 2>&1 || true
			fi
		elif [ "${_guest_id}" = "nb" ]; then
			${ELEVATE} cp "${_img_path}" "${_disk_img}"
			${ELEVATE} truncate -s "${_disk}" "${_disk_img}"
			_pubkey="$(_vm_find_ssh_pubkey)"
			cat <<- EOF | ${ELEVATE} tee "${_vm_dir}/${_vm_name}.conf" > "/dev/null"
				loader="uefi"
				cpu=${_cpus}
				memory=${_ram}
				bhyve_options="-w"
				network0_type="virtio-net"
				network0_switch="public"
				disk0_type="virtio-blk"
				disk0_name="disk0.img"
				utctime="yes"
			EOF
			if _vm_provision_netbsd_offline "${_disk_img}" "${_vm_user}" "${_pubkey}" "${_vm_ip}" "${_gw_ip}"; then
				_ui_sub "NetBSD provisionado offline via UFS (zero PTY); iniciando VM..."
				${ELEVATE} vm start "${_vm_name}"
				_wait_bhyve_ssh "${_vm_user}" "${_vm_ip}" || _wait_bhyve_ssh "root" "${_vm_ip}" || true
			else
				${ELEVATE} env PYTHONDONTWRITEBYTECODE=1 python3 "${_setup_root}/common/vm/serial-provision.py" \
					--guest nb --user "${_vm_user}" --pubkey "${_pubkey}" --ip "${_vm_ip}" --gw "${_gw_ip}" -- \
					vm console -w "${_vm_name}" &
				_spid=$!
				${ELEVATE} vm start "${_vm_name}"
				if ! wait "${_spid}"; then
					${ELEVATE} vm poweroff -f "${_vm_name}" > "/dev/null" 2>&1 || true
					[ -e "/dev/vmm/${_vm_name}" ] && ${ELEVATE} bhyvectl --destroy --vm="${_vm_name}" > "/dev/null" 2>&1 || true
					${ELEVATE} rm -f "${_vm_dir}/run.lock" 2> "/dev/null" || true
					_ui_err "Provisionamento serial da VM '${_vm_name}' (${_guest_id}) falhou."
					exit 1
				fi
				${ELEVATE} vm stop "${_vm_name}" > "/dev/null" 2>&1 || true
				_w=0
				while [ -e "/dev/vmm/${_vm_name}" ] && [ "${_w}" -lt 15 ]; do
					sleep 1; _w=$((_w + 1))
				done
				[ -e "/dev/vmm/${_vm_name}" ] && ${ELEVATE} vm poweroff -f "${_vm_name}" > "/dev/null" 2>&1 || true
				[ -e "/dev/vmm/${_vm_name}" ] && ${ELEVATE} bhyvectl --destroy --vm="${_vm_name}" > "/dev/null" 2>&1 || true
				${ELEVATE} rm -f "${_vm_dir}/run.lock" 2> "/dev/null" || true
				${ELEVATE} vm start "${_vm_name}"
			fi
		fi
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
		if [ "${_force}" -eq 0 ]; then
			printf "Remover VM Bhyve '%s' e disco? [s/N]: " "${_vm_name}"
			read -r _ans || _ans="n"
			case "${_ans}" in s|S|y|Y) ;; *) _ui_info "Cancelado."; exit 0 ;; esac
		fi
		${ELEVATE} vm stop "${_vm_name}" > "/dev/null" 2>&1 || true
		${ELEVATE} vm poweroff -f "${_vm_name}" > "/dev/null" 2>&1 || true
		[ -e "/dev/vmm/${_vm_name}" ] && ${ELEVATE} bhyvectl --destroy --vm="${_vm_name}" > "/dev/null" 2>&1 || true
		${ELEVATE} rm -f "${_vm_root}/${_vm_name}/run.lock" 2> "/dev/null" || true
		sleep 1
		${ELEVATE} vm destroy -f "${_vm_name}" > "/dev/null" 2>&1 || printf 'y\n' | ${ELEVATE} vm destroy "${_vm_name}" > "/dev/null" 2>&1 || true
		if [ "${_is_zfs}" -eq 1 ] && command -v zfs > "/dev/null" 2>&1 && zfs list -H -o name "${_zfs_root}/${_vm_name}" > "/dev/null" 2>&1; then
			${ELEVATE} zfs destroy -r "${_zfs_root}/${_vm_name}" 2> "/dev/null" || true
		fi
		[ -d "${_vm_root}/${_vm_name}" ] && ${ELEVATE} rm -rf "${_vm_root}/${_vm_name}" 2> "/dev/null" || true
		if [ -z "${_clean_ip}" ]; then
			_clean_ip="$(_vm_state_read "${_vm_name}" "VM_IP")"
		fi
		if [ -z "${_clean_ip}" ]; then
			case "${_vm_name}" in
				debian)  _clean_ip="$(_vm_default_ip lx)" ;;
				FreeBSD) _clean_ip="$(_vm_default_ip fb)" ;;
				OpenBSD) _clean_ip="$(_vm_default_ip ob)" ;;
				NetBSD)  _clean_ip="$(_vm_default_ip nb)" ;;
				OmniOS)  _clean_ip="$(_vm_default_ip il)" ;;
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
