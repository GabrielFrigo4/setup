#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Guest Elevation Helpers (Server & BSD doas)
# ----------------------------------------------------------------
set -eu

_vm_server_elev_cleanup() {
	[ "${_srv_elev_active}" -eq 1 ] || return 0
	_srv_elev_active=0
	case "${_guest_id}" in
		lx) ${_ssh_base} -o BatchMode=yes "root@${_vm_ip}" "rm -f /etc/sudoers.d/99-vm-bootstrap-tmp /etc/sudoers.d/90-cloud-init-users" > "/dev/null" 2>&1 || true ;;
		fb) ${_ssh_base} -o BatchMode=yes "root@${_vm_ip}" "if [ -f /usr/local/etc/doas.conf ] && grep -q '^permit nopass ' /usr/local/etc/doas.conf 2> '/dev/null'; then printf 'permit persist %s as root\n' '${_vm_user}' > /usr/local/etc/doas.conf && chmod 0400 /usr/local/etc/doas.conf; fi" > "/dev/null" 2>&1 || true ;;
		ob) ${_ssh_base} -o BatchMode=yes "root@${_vm_ip}" "if [ -f /etc/doas.conf ] && grep -q '^permit nopass ' /etc/doas.conf 2> '/dev/null'; then printf 'permit persist %s as root\n' '${_vm_user}' > /etc/doas.conf && chmod 0600 /etc/doas.conf; fi" > "/dev/null" 2>&1 || true ;;
		nb) ${_ssh_base} -o BatchMode=yes "root@${_vm_ip}" "if [ -f /usr/pkg/etc/doas.conf ] && grep -q '^permit nopass ' /usr/pkg/etc/doas.conf 2> '/dev/null'; then printf 'permit persist %s as root\n' '${_vm_user}' > /usr/pkg/etc/doas.conf && chmod 0400 /usr/pkg/etc/doas.conf; fi" > "/dev/null" 2>&1 || true ;;
		ix) ${_ssh_base} -o BatchMode=yes "root@${_vm_ip}" "usermod -P '' '${_vm_user}'" > "/dev/null" 2>&1 || true ;;
	esac
}

_vm_server_elev_enable() {
	[ "${_is_server}" -eq 1 ] || return 0
	[ "${_srv_elev_active}" -eq 0 ] || return 0
	[ "${_guest_id}" != "mx" ] || return 0
	[ "${_vm_user}" != "root" ] || return 0
	trap '_vm_server_elev_cleanup' EXIT INT TERM
	case "${_guest_id}" in
		lx) ${_ssh_base} "root@${_vm_ip}" "mkdir -p /etc/sudoers.d && printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' '${_vm_user}' > /etc/sudoers.d/99-vm-bootstrap-tmp && chmod 0440 /etc/sudoers.d/99-vm-bootstrap-tmp" ;;
		fb) ${_ssh_base} "root@${_vm_ip}" "mkdir -p /usr/local/etc && printf 'permit nopass %s as root\n' '${_vm_user}' > /usr/local/etc/doas.conf && chmod 0400 /usr/local/etc/doas.conf" ;;
		ob) ${_ssh_base} "root@${_vm_ip}" "printf 'permit nopass %s as root\n' '${_vm_user}' > /etc/doas.conf && chmod 0600 /etc/doas.conf" ;;
		nb) ${_ssh_base} "root@${_vm_ip}" "mkdir -p /usr/pkg/etc && printf 'permit nopass %s as root\n' '${_vm_user}' > /usr/pkg/etc/doas.conf && chmod 0400 /usr/pkg/etc/doas.conf" ;;
		ix) ${_ssh_base} "root@${_vm_ip}" "usermod -P 'Primary Administrator' '${_vm_user}'" ;;
	esac
	_srv_elev_active=1
}

_vm_bootstrap_bsd_doas() {
	if [ "${_guest_id}" = "fb" ]; then
		if ! ${_ssh_base} "${_vm_user}@${_vm_ip}" "command -v doas > '/dev/null' 2>&1 && { [ -f /usr/local/etc/doas.conf ] || [ -f /etc/doas.conf ]; }" 2> "/dev/null"; then
			_ui_step "Preparando DNS e doas via root no guest FreeBSD (${_vm_ip})..."
			${_ssh_base} "root@${_vm_ip}" /bin/sh -s -- "${_vm_user}" "${_doas_mode_word}" << 'EOF'
set -eu
_u="$1"; _mode="$2"
grep -q '^nameserver ' /etc/resolv.conf 2> "/dev/null" || {
	echo 'nameserver 1.1.1.1' > /etc/resolv.conf
	echo 'nameserver 9.9.9.9' >> /etc/resolv.conf
}
pkg -N > "/dev/null" 2>&1 || env ASSUME_ALWAYS_YES=yes pkg bootstrap -f || true
command -v doas > "/dev/null" 2>&1 || env ASSUME_ALWAYS_YES=yes pkg install -y security/doas
mkdir -p /usr/local/etc
printf 'permit %s %s as root\n' "${_mode}" "${_u}" > /usr/local/etc/doas.conf
chmod 0400 /usr/local/etc/doas.conf
EOF
		elif [ "${_is_server}" -eq 1 ]; then
			${_ssh_base} "root@${_vm_ip}" "if [ -f /usr/local/etc/doas.conf ] && grep -q '^permit nopass ' /usr/local/etc/doas.conf 2> '/dev/null'; then printf 'permit persist %s as root\n' '${_vm_user}' > /usr/local/etc/doas.conf && chmod 0400 /usr/local/etc/doas.conf; fi" || true
		fi
	fi

	if [ "${_guest_id}" = "nb" ]; then
		if ! ${_ssh_base} "${_vm_user}@${_vm_ip}" "PATH='/usr/pkg/bin:/usr/pkg/sbin:${PATH}'; command -v doas > '/dev/null' 2>&1 && { [ -f /usr/pkg/etc/doas.conf ] || [ -f /etc/doas.conf ]; }" 2> "/dev/null"; then
			_ui_step "Preparando pkgin e doas via root no guest NetBSD (${_vm_ip})..."
			${_ssh_base} "root@${_vm_ip}" /bin/sh -s -- "${_vm_user}" "${_doas_mode_word}" << 'EOF'
set -eu
_u="$1"; _mode="$2"
export PATH="/usr/pkg/bin:/usr/pkg/sbin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/sbin:${PATH}"
_nb_ver="$(uname -r | cut -d_ -f1)"
_nb_maj="${_nb_ver%%.*}"
_nb_arch="$(uname -m)"
export PKG_PATH="https://cdn.NetBSD.org/pub/pkgsrc/packages/NetBSD/${_nb_arch}/${_nb_ver}/All;https://ftp.netbsd.org/pub/pkgsrc/packages/NetBSD/${_nb_arch}/${_nb_ver}/All;https://cdn.NetBSD.org/pub/pkgsrc/packages/NetBSD/${_nb_arch}/${_nb_maj}.0/All;https://ftp.netbsd.org/pub/pkgsrc/packages/NetBSD/${_nb_arch}/${_nb_maj}.0/All"
command -v doas > "/dev/null" 2>&1 || pkg_add doas pkgin || pkg_add doas
mkdir -p /usr/pkg/etc/pkgin
echo "https://cdn.NetBSD.org/pub/pkgsrc/packages/NetBSD/${_nb_arch}/${_nb_ver}/All" > /usr/pkg/etc/pkgin/repositories.conf
printf 'permit %s %s as root\n' "${_mode}" "${_u}" > /usr/pkg/etc/doas.conf
chmod 0400 /usr/pkg/etc/doas.conf
EOF
		elif [ "${_is_server}" -eq 1 ]; then
			${_ssh_base} "root@${_vm_ip}" "if [ -f /usr/pkg/etc/doas.conf ] && grep -q '^permit nopass ' /usr/pkg/etc/doas.conf 2> '/dev/null'; then printf 'permit persist %s as root\n' '${_vm_user}' > /usr/pkg/etc/doas.conf && chmod 0400 /usr/pkg/etc/doas.conf; fi" || true
		fi
	fi
}
