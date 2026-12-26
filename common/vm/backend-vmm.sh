#!/usr/bin/env sh
# ----------------------------------------------------------------
# Backend: OpenBSD vmm / vmctl VM Lifecycle
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"

_vm_require_bare_metal "vmm" || exit 1

_action="${1:-}"
_vm_name="${2:-}"
[ "$#" -ge 2 ] && shift 2 || { _ui_err "Uso: backend-vmm.sh <create|destroy|ip> <nome> [args...]"; exit 1; }
case "${_vm_name}" in ""|.|..|*[!A-Za-z0-9._-]*) _ui_err "Nome de VM inválido: '${_vm_name}'."; exit 1 ;; esac
_vmm_dir="${VMM_DIR:-/var/vmm}"

case "${_action}" in
	create)
		if [ "${VM_GUI:-0}" = "1" ]; then
			_ui_err "OpenBSD vmm(4)/vmd(8) não suporta framebuffer gráfico (--gui); use modo --cli (serial)."
			exit 1
		fi
		_guest_id="$1"; _img_path="$2"; _vm_user="$3"; _vm_ip="$4"; _ram="$5"; _cpus="$6"; _disk="$7"
		[ "$(uname -m 2> "/dev/null")" = "amd64" ] || { _ui_err "OpenBSD vmm(4) suporta somente amd64."; exit 1; }
		command -v vmctl > "/dev/null" 2>&1 || { _ui_err "vmctl não encontrado."; exit 1; }
		${ELEVATE} rcctl enable vmd > "/dev/null" 2>&1 || true
		${ELEVATE} rcctl start vmd > "/dev/null" 2>&1 || true
		${ELEVATE} mkdir -p "${_vmm_dir}/${_vm_name}"
		_disk_img="${_vmm_dir}/${_vm_name}/disk.qcow2"
		if [ "${_guest_id}" = "nb" ]; then
			${ELEVATE} vmctl create -s "${_disk}" "${_disk_img}" 2> "/dev/null" || ${ELEVATE} dd if="${_img_path}" of="${_disk_img}" bs=1m
		elif [ "${_guest_id}" = "lx" ] || [ "${_guest_id}" = "fb" ] || [ "${_guest_id}" = "ix" ]; then
			command -v qemu-img > "/dev/null" 2>&1 || ${ELEVATE} pkg_add -I qemu
			${ELEVATE} cp "${_img_path}" "${_disk_img}"
			${ELEVATE} qemu-img resize "${_disk_img}" "${_disk}" > "/dev/null"
			_tmp_dir="$(_vm_mktemp_dir)" || exit 1
			trap 'rm -rf "${_tmp_dir}" 2> "/dev/null" || true' EXIT INT TERM
			_tmp_iso="${_tmp_dir}/cidata.iso"
			_vm_build_cidata_iso "${_guest_id}" "${_vm_name}" "${_vm_user}" "" "" "${_tmp_iso}"
			${ELEVATE} mv -f "${_tmp_iso}" "${_vmm_dir}/${_vm_name}/cidata.iso"
			rm -rf "${_tmp_dir}"
			trap - EXIT INT TERM
		else
			${ELEVATE} vmctl create -s "${_disk}" "${_disk_img}"
		fi
		[ -f "/etc/vm.conf" ] || ${ELEVATE} touch "/etc/vm.conf"
		_vmm_cdrom=""
		[ -f "${_vmm_dir}/${_vm_name}/cidata.iso" ] && _vmm_cdrom="cdrom \"${_vmm_dir}/${_vm_name}/cidata.iso\""
		if ! grep -q "vm \"${_vm_name}\"" "/etc/vm.conf" 2> "/dev/null"; then
			{
				printf 'vm "%s" {\n\tmemory %s\n' "${_vm_name}" "${_ram}"
				[ "${_cpus:-1}" -gt 1 ] 2> "/dev/null" && printf '\tcpus %s\n' "${_cpus}"
				printf '\tdisk "%s"\n' "${_disk_img}"
				[ -n "${_vmm_cdrom}" ] && printf '\t%s\n' "${_vmm_cdrom}"
				printf '\tlocal interface\n}\n'
			} | ${ELEVATE} tee -a "/etc/vm.conf" > "/dev/null"
		fi
		${ELEVATE} vmctl reload
		if [ "${_guest_id}" = "ob" ] && [ -f "${_img_path}" ]; then
			${ELEVATE} vmctl start -b "${_img_path}" "${_vm_name}"
			_ui_sub "OpenBSD vmm(4) iniciado direto com bsd.rd oficial (zero PTY); use 'vmctl console ${_vm_name}' ou autoinstall(8) via dhcpd/httpd."
		else
			${ELEVATE} vmctl start "${_vm_name}"
		fi
		${ELEVATE} rm -f "${_vmm_dir}/${_vm_name}/cidata.iso" 2> "/dev/null" || true
		_ui_ok "VM '${_vm_name}' provisionada no OpenBSD vmm!"
		;;
	destroy)
		_force=0
		[ "${1:-}" = "--force" ] || [ "${1:-}" = "-f" ] && _force=1
		if [ "${_force}" -eq 0 ] && ! _ui_confirm "Remover VM vmm '${_vm_name}'?"; then
			_ui_info "Cancelado."; exit 0
		fi
		${ELEVATE} vmctl stop -f "${_vm_name}" > "/dev/null" 2>&1 || true
		if [ -f "/etc/vm.conf" ] && grep -q "vm \"${_vm_name}\"" "/etc/vm.conf" 2> "/dev/null"; then
			_tmp_vmconf="$(_vm_mktemp_dir)" || exit 1
			trap 'rm -rf "${_tmp_vmconf}" 2> "/dev/null" || true' EXIT INT TERM
			awk -v name="\"${_vm_name}\"" '
				$1 == "vm" && $2 == name && $0 ~ /\{/ { skip=1; next }
				skip && /\}/ { skip=0; next }
				!skip { print }
			' "/etc/vm.conf" >| "${_tmp_vmconf}/vm.conf"
			${ELEVATE} cp "${_tmp_vmconf}/vm.conf" "/etc/vm.conf"
			rm -rf "${_tmp_vmconf}"
			trap - EXIT INT TERM
			${ELEVATE} vmctl reload > "/dev/null" 2>&1 || true
		fi
		${ELEVATE} rm -rf "${_vmm_dir}/${_vm_name}"
		_vm_state_delete "${_vm_name}"
		_ui_ok "VM '${_vm_name}' removida sem vestígios!"
		;;
	ip)
		_tty_dev="$(vmctl status 2> "/dev/null" | awk -v v="${_vm_name}" '$NF == v {print $(NF-2); exit}' || true)"
		printf '%s\n' "${_tty_dev:-desconhecido}"
		;;
	*)
		_ui_err "Ação desconhecida para backend-vmm.sh: ${_action}"
		exit 1
		;;
esac
