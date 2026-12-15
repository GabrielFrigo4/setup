#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Shared Zero-Touch VM Provisioning Helpers
# ----------------------------------------------------------------
set -eu

_vm_require_bare_metal() {
	_venv="${DETECTED_VIRT_ENV:-$(command -v _detect_virt_env > "/dev/null" 2>&1 && _detect_virt_env || echo "bare-metal")}"
	if [ "${_venv}" != "bare-metal" ]; then
		_ui_err "Operação '${1:-vm}' bloqueada: ambiente '${_venv}' detectado (VMs exigem bare-metal)."
		return 1
	fi
	return 0
}

_vm_host_arch() {
	case "$(uname -m 2> "/dev/null" || echo x86_64)" in
		arm64|aarch64) echo "arm64" ;;
		*)             echo "amd64" ;;
	esac
}

_vm_find_ssh_pubkey() {
	_k=""
	for _k in \
		"${VM_SSH_PUBKEY:-}" \
		"${HOME}/.ssh/id_ed25519.pub" \
		"${HOME}/.ssh/id_ecdsa.pub" \
		"${HOME}/.ssh/id_rsa.pub"; do
		if [ -n "${_k}" ] && [ -r "${_k}" ]; then
			head -n 1 "${_k}"
			return 0
		fi
	done
	return 1
}

_vm_default_user() {
	case "$1" in
		lx) echo "${LINUX_HOST_USER:-debian}" ;;
		fb) echo "${FREEBSD_HOST_USER:-${FREEBSD_USER:-freebsd}}" ;;
		ob) echo "${OPENBSD_HOST_USER:-${OPENBSD_USER:-openbsd}}" ;;
		nb) echo "${NETBSD_HOST_USER:-${NETBSD_USER:-netbsd}}" ;;
		ix) echo "${ILLUMOS_HOST_USER:-${OMNIOS_USER:-omnios}}" ;;
		wn) echo "${WINDOWS_HOST_USER:-${WINDOWS_USER:-windows}}" ;;
		mx) echo "${MACOS_HOST_USER:-${MACOS_USER:-macos}}" ;;
		*)  echo "${USER:-admin}" ;;
	esac
}

_vm_default_ip() {
	case "$1" in
		lx) echo "${LINUX_HOST_IP:-192.168.8.2}" ;;
		fb) echo "${FREEBSD_HOST_IP:-${FREEBSD_IP:-192.168.8.3}}" ;;
		ob) echo "${OPENBSD_HOST_IP:-${OPENBSD_IP:-192.168.8.4}}" ;;
		nb) echo "${NETBSD_HOST_IP:-${NETBSD_IP:-192.168.8.5}}" ;;
		ix) echo "${ILLUMOS_HOST_IP:-${OMNIOS_IP:-192.168.8.6}}" ;;
		wn) echo "${WINDOWS_HOST_IP:-${WINDOWS_IP:-192.168.8.7}}" ;;
		mx) echo "${MACOS_HOST_IP:-${MACOS_IP:-192.168.8.8}}" ;;
		*)  echo "" ;;
	esac
}

. "${_setup_root}/common/vm/state.sh"

_vm_find_vault_key() {
	_k=""
	for _k in \
		"${VAULT_KEY_PATH:-}" \
		"${HOME}/.config/vault/vault.key" \
		"${HOME}/.local/share/vault.key" \
		"${HOME}/.ssh/vault.key" \
		"${HOME}/vault.key"; do
		if [ -n "${_k}" ] && [ -r "${_k}" ]; then
			printf '%s\n' "${_k}"
			return 0
		fi
	done
	return 1
}

_vm_validate_share_dir() {
	_sdir="${1:-}"
	_smode="${2:-rw}"
	[ -n "${_sdir}" ] || _sdir="${HOME:-}"
	_sdir="${_sdir%/}"
	[ -z "${_sdir}" ] && _sdir="/"
	if [ "${_sdir}" = "/" ] && [ "${_smode}" != "ro" ]; then
		_ui_err "Montagem em escrita da raiz '/' do host bloqueada por segurança. Use --share <dir> ou --share-ro <dir>."
		return 1
	fi
	printf '%s\n' "${_sdir}"
}

_vm_default_gw() {
	echo "${LINUX_HOST_GATEWAY:-192.168.8.1}"
}

_vm_clean_known_hosts() {
	_host="${1:-}"
	_port="${2:-22}"
	[ -n "${_host}" ] || return 0
	[ -f "${HOME}/.ssh/known_hosts" ] || return 0
	command -v ssh-keygen > "/dev/null" 2>&1 || return 0
	if [ "${_port}" != "22" ]; then
		ssh-keygen -R "[${_host}]:${_port}" > "/dev/null" 2>&1 || true
	else
		ssh-keygen -R "${_host}" > "/dev/null" 2>&1 || true
	fi
}

_vm_image_cache_dir() {
	if [ -n "${VM_IMAGE_CACHE:-}" ]; then
		echo "${VM_IMAGE_CACHE}"
	elif [ "$(uname -s 2> "/dev/null")" = "FreeBSD" ] && [ -d "/zroot/vm/.iso" ] && [ -w "/zroot/vm/.iso" ]; then
		echo "/zroot/vm/.iso"
	else
		echo "${XDG_CACHE_HOME:-${HOME}/.cache}/vm-images"
	fi
}

_vm_postboot_openbsd() {
	_ob_user="${1:-openbsd}"
	_ob_ip="${2:-}"
	_ob_port="${3:-22}"
	[ -n "${_ob_ip}" ] || return 0
	_vm_clean_known_hosts "${_ob_ip}" "${_ob_port}"
	_w=0
	while [ "${_w}" -lt 30 ]; do
		if ssh -p "${_ob_port}" -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "root@${_ob_ip}" 			"printf 'permit nopass %s as root\n' '${_ob_user}' > /etc/doas.conf && chmod 0600 /etc/doas.conf && (grep -q '^AcceptEnv COLORTERM' /etc/ssh/sshd_config || printf 'AcceptEnv COLORTERM TERM_PROGRAM RAW_TTY LC_RAW_TTY UNIVERSAL_RAW_TTY\n' >> /etc/ssh/sshd_config) && rcctl reload sshd" > "/dev/null" 2>&1; then
			return 0
		fi
		sleep 2
		_w=$((_w + 1))
	done
	return 1
}

_VM_VIRSH_MODE=""
_vm_virsh() {
	_vv_uri="${LIBVIRT_DEFAULT_URI:-qemu:///system}"
	if [ -z "${_VM_VIRSH_MODE}" ]; then
		if [ "$(id -u)" -eq 0 ] || { command -v timeout > "/dev/null" 2>&1 && timeout 2 virsh -c "${_vv_uri}" list > "/dev/null" 2>&1; }; then
			_VM_VIRSH_MODE="direct"
		else
			_VM_VIRSH_MODE="elevate"
		fi
	fi
	if [ "${_VM_VIRSH_MODE}" = "direct" ]; then
		virsh -c "${_vv_uri}" "$@"
	else
		${ELEVATE} virsh -c "${_vv_uri}" "$@"
	fi
}

. "${_setup_root}/common/vm/cidata.sh"
