#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Guest Elevation Helpers (Server & sudo/doas Parity)
# ----------------------------------------------------------------
set -eu

_vm_elev_paths() {
	case "$1" in
		lx) _ep_doas="/etc/doas.conf"; _ep_dmode="0400"; _ep_sdir="/etc/sudoers.d" ;;
		fb) _ep_doas="/usr/local/etc/doas.conf"; _ep_dmode="0400"; _ep_sdir="/usr/local/etc/sudoers.d" ;;
		ob) _ep_doas="/etc/doas.conf"; _ep_dmode="0600"; _ep_sdir="/etc/sudoers.d" ;;
		nb) _ep_doas="/usr/pkg/etc/doas.conf"; _ep_dmode="0400"; _ep_sdir="/usr/pkg/etc/sudoers.d" ;;
		*)  _ep_doas=""; _ep_dmode=""; _ep_sdir="" ;;
	esac
}

_vm_server_elev_cleanup() {
	[ "${_srv_elev_active}" -eq 1 ] || return 0
	_srv_elev_active=0
	if [ "${_guest_id}" = "ix" ]; then
		${_ssh_base} -o BatchMode=yes "root@${_vm_ip}" "usermod -P '' '${_vm_user}'" > "/dev/null" 2>&1 || true
		return 0
	fi
	_vm_elev_paths "${_guest_id}"
	[ -n "${_ep_doas}" ] || return 0
	${_ssh_base} -o BatchMode=yes "root@${_vm_ip}" /bin/sh -s -- "${_guest_id}" "${_vm_user}" "${_ep_doas}" "${_ep_dmode}" "${_ep_sdir}" > "/dev/null" 2>&1 << 'EOF' || true
set -eu
export PATH="/usr/pkg/bin:/usr/pkg/sbin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/sbin:${PATH}"
_gid="$1"; _u="$2"; _df="$3"; _dm="$4"; _sd="$5"
rm -f "${_sd}/99-vm-bootstrap-tmp"
[ "${_gid}" = "lx" ] && rm -f "${_sd}/90-cloud-init-users"
if command -v sudo > "/dev/null" 2>&1; then
	mkdir -p "${_sd}"
	printf '%s ALL=(ALL:ALL) ALL\n' "${_u}" > "${_sd}/90-vm-${_u}"
	chmod 0440 "${_sd}/90-vm-${_u}"
fi
if [ -f "${_df}" ] && grep -q '^permit nopass ' "${_df}" 2> "/dev/null"; then
	printf 'permit persist %s as root\n' "${_u}" > "${_df}"
	chmod "${_dm}" "${_df}"
fi
if [ "${_gid}" = "lx" ] && [ -f /etc/doas.d/90-vm.conf ] && grep -q '^permit nopass ' /etc/doas.d/90-vm.conf 2> "/dev/null"; then
	printf 'permit persist %s as root\n' "${_u}" > /etc/doas.d/90-vm.conf
	chmod 0400 /etc/doas.d/90-vm.conf
fi
EOF
}

_vm_server_elev_enable() {
	[ "${_is_server}" -eq 1 ] || return 0
	[ "${_srv_elev_active}" -eq 0 ] || return 0
	[ "${_guest_id}" != "mx" ] || return 0
	[ "${_vm_user}" != "root" ] || return 0
	trap '_vm_server_elev_cleanup' EXIT INT TERM
	if [ "${_guest_id}" = "ix" ]; then
		${_ssh_base} "root@${_vm_ip}" "usermod -P 'Primary Administrator' '${_vm_user}'"
		_srv_elev_active=1
		return 0
	fi
	_vm_elev_paths "${_guest_id}"
	[ -n "${_ep_doas}" ] || return 0
	${_ssh_base} "root@${_vm_ip}" /bin/sh -s -- "${_guest_id}" "${_vm_user}" "${_ep_doas}" "${_ep_dmode}" "${_ep_sdir}" << 'EOF'
set -eu
export PATH="/usr/pkg/bin:/usr/pkg/sbin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/sbin:${PATH}"
_gid="$1"; _u="$2"; _df="$3"; _dm="$4"; _sd="$5"
if [ "${_gid}" = "lx" ] || command -v sudo > "/dev/null" 2>&1; then
	mkdir -p "${_sd}"
	printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "${_u}" > "${_sd}/99-vm-bootstrap-tmp"
	chmod 0440 "${_sd}/99-vm-bootstrap-tmp"
fi
if [ "${_gid}" != "lx" ] || command -v doas > "/dev/null" 2>&1; then
	mkdir -p "$(dirname "${_df}")"
	printf 'permit nopass %s as root\n' "${_u}" > "${_df}"
	chmod "${_dm}" "${_df}"
	if [ "${_gid}" = "lx" ] && [ -d /etc/doas.d ]; then
		printf 'permit nopass %s as root\n' "${_u}" > /etc/doas.d/90-vm.conf
		chmod 0400 /etc/doas.d/90-vm.conf
	fi
fi
EOF
	_srv_elev_active=1
}

_vm_bootstrap_bsd_doas() {
	case "${_vm_user:-}" in ""|*[!A-Za-z0-9._-]*|[0-9-]*|.*) _ui_err "Usuário inválido: '${_vm_user:-}'."; return 1 ;; esac
	_eff_mode="${_doas_mode_word}"; [ "${_srv_elev_active:-0}" -eq 1 ] && _eff_mode="nopass"
	case "${_guest_id}" in
		lx)
			_lx_need=0
			if ! ${_ssh_base} "${_vm_user}@${_vm_ip}" "command -v doas > '/dev/null' 2>&1 && [ -f /etc/doas.conf ] && command -v sudo > '/dev/null' 2>&1 && [ -f '/etc/sudoers.d/90-vm-${_vm_user}' ]" 2> "/dev/null"; then
				_lx_need=1
			elif [ "${_eff_mode}" = "persist" ] && ${_ssh_base} "root@${_vm_ip}" "grep -q '^permit nopass ' /etc/doas.conf /etc/doas.d/90-vm.conf 2> '/dev/null' || grep -q 'NOPASSWD' '/etc/sudoers.d/90-vm-${_vm_user}' 2> '/dev/null'" 2> "/dev/null"; then
				_lx_need=1
			fi
			[ "${_lx_need}" -eq 1 ] || return 0
			_ui_step "Garantindo paridade sudo/doas no guest Linux (${_vm_ip})..."
			${_ssh_base} -o BatchMode=yes "root@${_vm_ip}" /bin/sh -s -- "${_vm_user}" "${_eff_mode}" << 'EOF' || return 1
set -eu
_u="$1"; _mode="$2"
if command -v apk > "/dev/null" 2>&1; then
	if ! command -v doas > "/dev/null" 2>&1 || ! command -v sudo > "/dev/null" 2>&1; then
		apk update > "/dev/null" 2>&1 || true
		apk add --no-cache doas sudo > "/dev/null" 2>&1 || {
			apk add --no-cache doas > "/dev/null" 2>&1 || true
			apk add --no-cache sudo > "/dev/null" 2>&1 || true
		}
	fi
elif command -v apt-get > "/dev/null" 2>&1; then
	if ! command -v doas > "/dev/null" 2>&1 || ! command -v sudo > "/dev/null" 2>&1; then
		apt-get update -qq > "/dev/null" 2>&1 || true
		command -v sudo > "/dev/null" 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get install -y sudo > "/dev/null" 2>&1 || true
		command -v doas > "/dev/null" 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get install -y opendoas > "/dev/null" 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get install -y doas > "/dev/null" 2>&1 || true
	fi
elif command -v dnf > "/dev/null" 2>&1; then
	command -v sudo > "/dev/null" 2>&1 || dnf install -y sudo > "/dev/null" 2>&1 || true
	command -v doas > "/dev/null" 2>&1 || dnf install -y opendoas > "/dev/null" 2>&1 || true
elif command -v pacman > "/dev/null" 2>&1; then
	command -v sudo > "/dev/null" 2>&1 || pacman -Sy --noconfirm sudo > "/dev/null" 2>&1 || true
	command -v doas > "/dev/null" 2>&1 || pacman -Sy --noconfirm opendoas > "/dev/null" 2>&1 || true
elif command -v zypper > "/dev/null" 2>&1; then
	command -v sudo > "/dev/null" 2>&1 || zypper --non-interactive install sudo > "/dev/null" 2>&1 || true
	command -v doas > "/dev/null" 2>&1 || zypper --non-interactive install opendoas > "/dev/null" 2>&1 || true
elif command -v xbps-install > "/dev/null" 2>&1; then
	command -v sudo > "/dev/null" 2>&1 || xbps-install -Sy sudo > "/dev/null" 2>&1 || true
	command -v doas > "/dev/null" 2>&1 || xbps-install -Sy opendoas > "/dev/null" 2>&1 || true
fi
if command -v doas > "/dev/null" 2>&1; then
	printf 'permit %s %s as root\n' "${_mode}" "${_u}" > /etc/doas.conf
	chmod 0400 /etc/doas.conf
	if [ -d /etc/doas.d ]; then
		printf 'permit %s %s as root\n' "${_mode}" "${_u}" > /etc/doas.d/90-vm.conf
		chmod 0400 /etc/doas.d/90-vm.conf
	fi
fi
if command -v sudo > "/dev/null" 2>&1; then
	mkdir -p /etc/sudoers.d
	if [ "${_mode}" = "persist" ]; then
		printf '%s ALL=(ALL:ALL) ALL\n' "${_u}" > "/etc/sudoers.d/90-vm-${_u}"
	else
		printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "${_u}" > "/etc/sudoers.d/90-vm-${_u}"
	fi
	chmod 0440 "/etc/sudoers.d/90-vm-${_u}"
fi
EOF
			;;
		fb)
			if ! ${_ssh_base} "${_vm_user}@${_vm_ip}" "command -v doas > '/dev/null' 2>&1 && [ -f /usr/local/etc/doas.conf ] && command -v sudo > '/dev/null' 2>&1 && [ -f '/usr/local/etc/sudoers.d/90-vm-${_vm_user}' ]" 2> "/dev/null"; then
				_ui_step "Preparando DNS, doas e sudo via root no guest FreeBSD (${_vm_ip})..."
				${_ssh_base} "root@${_vm_ip}" /bin/sh -s -- "${_vm_user}" "${_eff_mode}" << 'EOF'
set -eu
_u="$1"; _mode="$2"
grep -q '^nameserver ' /etc/resolv.conf 2> "/dev/null" || {
	echo 'nameserver 1.1.1.1' > /etc/resolv.conf
	echo 'nameserver 9.9.9.9' >> /etc/resolv.conf
}
pkg -N > "/dev/null" 2>&1 || env ASSUME_ALWAYS_YES=yes pkg bootstrap -f || true
command -v doas > "/dev/null" 2>&1 || env ASSUME_ALWAYS_YES=yes pkg install -y doas
command -v sudo > "/dev/null" 2>&1 || env ASSUME_ALWAYS_YES=yes pkg install -y sudo || true
mkdir -p /usr/local/etc
printf 'permit %s %s as root\n' "${_mode}" "${_u}" > /usr/local/etc/doas.conf
chmod 0400 /usr/local/etc/doas.conf
if command -v sudo > "/dev/null" 2>&1; then
	mkdir -p /usr/local/etc/sudoers.d
	if [ "${_mode}" = "persist" ]; then printf '%s ALL=(ALL:ALL) ALL\n' "${_u}" > "/usr/local/etc/sudoers.d/90-vm-${_u}"; else printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "${_u}" > "/usr/local/etc/sudoers.d/90-vm-${_u}"; fi
	chmod 0440 "/usr/local/etc/sudoers.d/90-vm-${_u}"
fi
EOF
			elif [ "${_eff_mode}" = "persist" ]; then
				${_ssh_base} "root@${_vm_ip}" /bin/sh -s -- "${_vm_user}" << 'PEOF' || true
if [ -f /usr/local/etc/doas.conf ] && grep -q '^permit nopass ' /usr/local/etc/doas.conf 2> '/dev/null'; then printf 'permit persist %s as root\n' "$1" > /usr/local/etc/doas.conf && chmod 0400 /usr/local/etc/doas.conf; fi; command -v sudo > '/dev/null' 2>&1 && { printf '%s ALL=(ALL:ALL) ALL\n' "$1" > "/usr/local/etc/sudoers.d/90-vm-$1" && chmod 0440 "/usr/local/etc/sudoers.d/90-vm-$1"; }
PEOF
			fi
			;;
		ob)
			if ! ${_ssh_base} "${_vm_user}@${_vm_ip}" "[ -f /etc/doas.conf ] && command -v sudo > '/dev/null' 2>&1 && [ -f '/etc/sudoers.d/90-vm-${_vm_user}' ]" 2> "/dev/null"; then
				_ui_step "Garantindo doas e sudo via root no guest OpenBSD (${_vm_ip})..."
				${_ssh_base} "root@${_vm_ip}" /bin/sh -s -- "${_vm_user}" "${_eff_mode}" << 'EOF' || return 1
set -eu
_u="$1"; _mode="$2"
printf 'permit %s %s as root\n' "${_mode}" "${_u}" > /etc/doas.conf
chmod 0600 /etc/doas.conf
command -v sudo > "/dev/null" 2>&1 || pkg_add -I sudo-- > "/dev/null" 2>&1 || pkg_add -I sudo > "/dev/null" 2>&1 || true
if command -v sudo > "/dev/null" 2>&1; then
	mkdir -p /etc/sudoers.d
	if [ "${_mode}" = "persist" ]; then
		printf '%s ALL=(ALL:ALL) ALL\n' "${_u}" > "/etc/sudoers.d/90-vm-${_u}"
	else
		printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "${_u}" > "/etc/sudoers.d/90-vm-${_u}"
	fi
	chmod 0440 "/etc/sudoers.d/90-vm-${_u}"
fi
EOF
			elif [ "${_eff_mode}" = "persist" ]; then
				${_ssh_base} "root@${_vm_ip}" /bin/sh -s -- "${_vm_user}" << 'PEOF' || true
if [ -f /etc/doas.conf ] && grep -q '^permit nopass ' /etc/doas.conf 2> '/dev/null'; then printf 'permit persist %s as root\n' "$1" > /etc/doas.conf && chmod 0600 /etc/doas.conf; fi; command -v sudo > '/dev/null' 2>&1 && { printf '%s ALL=(ALL:ALL) ALL\n' "$1" > "/etc/sudoers.d/90-vm-$1" && chmod 0440 "/etc/sudoers.d/90-vm-$1"; }
PEOF
			fi
			;;
		nb)
			if ! ${_ssh_base} "${_vm_user}@${_vm_ip}" "PATH=\"/usr/pkg/bin:/usr/pkg/sbin:\${PATH}\"; command -v doas > '/dev/null' 2>&1 && [ -f /usr/pkg/etc/doas.conf ] && command -v sudo > '/dev/null' 2>&1 && [ -f '/usr/pkg/etc/sudoers.d/90-vm-${_vm_user}' ]" 2> "/dev/null"; then
				_ui_step "Preparando pkgin, doas e sudo via root no guest NetBSD (${_vm_ip})..."
				${_ssh_base} "root@${_vm_ip}" /bin/sh -s -- "${_vm_user}" "${_eff_mode}" << 'EOF'
set -eu
_u="$1"; _mode="$2"
export PATH="/usr/pkg/bin:/usr/pkg/sbin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/sbin:${PATH}"
_nb_ver="$(uname -r | cut -d_ -f1)"
_nb_maj="${_nb_ver%%.*}"
_nb_arch="$(uname -m)"
export PKG_PATH="https://cdn.NetBSD.org/pub/pkgsrc/packages/NetBSD/${_nb_arch}/${_nb_ver}/All;https://ftp.netbsd.org/pub/pkgsrc/packages/NetBSD/${_nb_arch}/${_nb_ver}/All;https://cdn.NetBSD.org/pub/pkgsrc/packages/NetBSD/${_nb_arch}/${_nb_maj}.0/All;https://ftp.netbsd.org/pub/pkgsrc/packages/NetBSD/${_nb_arch}/${_nb_maj}.0/All"
if ! command -v doas > "/dev/null" 2>&1; then
	pkg_add doas pkgin sudo || pkg_add doas pkgin || pkg_add doas
fi
command -v sudo > "/dev/null" 2>&1 || pkg_add sudo || true
mkdir -p /usr/pkg/etc/pkgin
echo "https://cdn.NetBSD.org/pub/pkgsrc/packages/NetBSD/${_nb_arch}/${_nb_ver}/All" > /usr/pkg/etc/pkgin/repositories.conf
printf 'permit %s %s as root\n' "${_mode}" "${_u}" > /usr/pkg/etc/doas.conf
chmod 0400 /usr/pkg/etc/doas.conf
if command -v sudo > "/dev/null" 2>&1; then
	mkdir -p /usr/pkg/etc/sudoers.d
	if [ "${_mode}" = "persist" ]; then
		printf '%s ALL=(ALL:ALL) ALL\n' "${_u}" > "/usr/pkg/etc/sudoers.d/90-vm-${_u}"
	else
		printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "${_u}" > "/usr/pkg/etc/sudoers.d/90-vm-${_u}"
	fi
	chmod 0440 "/usr/pkg/etc/sudoers.d/90-vm-${_u}"
fi
EOF
			elif [ "${_eff_mode}" = "persist" ]; then
				${_ssh_base} "root@${_vm_ip}" "PATH=\"/usr/pkg/bin:/usr/pkg/sbin:\${PATH}\"; if [ -f /usr/pkg/etc/doas.conf ] && grep -q '^permit nopass ' /usr/pkg/etc/doas.conf 2> '/dev/null'; then printf 'permit persist %s as root\n' '${_vm_user}' > /usr/pkg/etc/doas.conf && chmod 0400 /usr/pkg/etc/doas.conf; fi; if command -v sudo > '/dev/null' 2>&1; then printf '%s ALL=(ALL:ALL) ALL\n' '${_vm_user}' > '/usr/pkg/etc/sudoers.d/90-vm-${_vm_user}' && chmod 0440 '/usr/pkg/etc/sudoers.d/90-vm-${_vm_user}'; fi" || true
			fi
			;;
	esac
}

_vm_ssh_bin() {
	if [ -n "${USERPROFILE:-}" ] && [ -x "/c/Windows/System32/OpenSSH/ssh.exe" ]; then
		printf '%s' "/c/Windows/System32/OpenSSH/ssh.exe"
	else
		printf '%s' "ssh"
	fi
}

_vm_ssh_id_opt() {
	[ -n "${USERPROFILE:-}" ] || return 0
	_wp="$(cygpath -u "${USERPROFILE}" 2> "/dev/null" || printf '%s' "${USERPROFILE}")"
	if [ -x "/c/Windows/System32/OpenSSH/ssh.exe" ]; then
		for _wk in "${_wp}/.ssh/id_ed25519" "${_wp}/.ssh/id_ecdsa" "${_wp}/.ssh/id_rsa"; do
			[ -f "${_wk}" ] && { _wwk="$(cygpath -m "${_wk}" 2> "/dev/null" || printf '%s' "${_wk}")"; printf '%s' "-i ${_wwk} -o IdentitiesOnly=yes"; return 0; }
		done
	elif [ ! -f "${HOME}/.ssh/id_ed25519" ] && [ ! -f "${HOME}/.ssh/id_ecdsa" ] && [ ! -f "${HOME}/.ssh/id_rsa" ]; then
		for _wk in "${_wp}/.ssh/id_ed25519" "${_wp}/.ssh/id_ecdsa" "${_wp}/.ssh/id_rsa"; do
			[ -f "${_wk}" ] && { printf '%s' "-i ${_wk}"; return 0; }
		done
	fi
}
