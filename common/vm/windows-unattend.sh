#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Windows Unattended Provisioning & VirtIO ISO Engine
# ----------------------------------------------------------------
set -eu

_vm_resolve_virtio_win_iso() {
	_vm_py virtio-iso "${1:-0}"
}

_vm_resolve_windows_iso() {
	_vm_py windows-iso "${1:-}" "${2:-0}"
}

_vm_build_windows_unattend_iso() {
	_vm_py unattend "$1" "$2" "$3" "$4" "$5"
}

_vm_bhyve_create_windows() {
	_wb_dir="$1"; _wb_name="$2"; _wb_img="$3"; _wb_user="$4"; _wb_ip="$5"; _wb_gw="$6"; _wb_mac="$7"; _wb_ram="$8"; _wb_cpus="$9"
	_wb_disk="${10:-40G}"
	${ELEVATE} truncate -s "${_wb_disk}" "${_wb_dir}/disk0.img"
	_wb_virtio="${VM_VIRTIO_ISO:-}"
	_wb_u_iso="${_wb_dir}/autounattend.iso"
	_wb_tmp="$(_vm_mktemp_dir)" || return 1
	trap 'rm -rf "${_wb_tmp}" 2> "/dev/null" || true' EXIT INT TERM
	_vm_build_windows_unattend_iso "${_wb_name}" "${_wb_user}" "${_wb_ip}" "${_wb_gw}" "${_wb_tmp}/autounattend.iso"
	${ELEVATE} mv -f "${_wb_tmp}/autounattend.iso" "${_wb_u_iso}"
	rm -rf "${_wb_tmp}"
	trap - EXIT INT TERM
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
	_wait_bhyve_ssh "${_wb_user}" "${_wb_ip}" 512 || _ui_warn "Windows '${_wb_name}' não respondeu via SSH em ${_wb_ip}."
	${ELEVATE} sed -i '' -e '/disk1_/d' -e '/disk2_/d' -e '/disk3_/d' "${_wb_dir}/${_wb_name}.conf" 2> "/dev/null" || true
	${ELEVATE} rm -f "${_wb_u_iso}" 2> "/dev/null" || true
}
