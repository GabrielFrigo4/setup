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
if [ -z "${ELEVATE+x}" ] && [ -f "${_setup_root:-}/core/elevate.sh" ]; then
	. "${_setup_root}/core/elevate.sh"
fi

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
		if [ "$(id -u)" -eq 0 ] || id -Gn 2> "/dev/null" | grep -qw libvirt; then
			_VM_VIRSH_MODE="direct"
		else
			_VM_VIRSH_MODE="elevate"
		fi
	fi
	if [ "${_VM_VIRSH_MODE}" = "direct" ]; then
		LC_ALL=C virsh -c "${_vv_uri}" "$@"
	else
		${ELEVATE:-} env LC_ALL=C virsh -c "${_vv_uri}" "$@"
	fi
}

_vm_kvm_resolve_ip() {
	_kri_vm="$1"; _kri_max="${2:-15}"; _kri_i=0
	while [ "${_kri_i}" -lt "${_kri_max}" ]; do
		_kri_ip="$(_vm_virsh domifaddr "${_kri_vm}" 2> "/dev/null" | awk '$3=="ipv4"{print $4}' | cut -d/ -f1 | head -n 1 || true)"
		[ -n "${_kri_ip}" ] && { printf '%s\n' "${_kri_ip}"; return 0; }
		_kri_i=$((_kri_i + 1))
		[ "${_kri_i}" -lt "${_kri_max}" ] && sleep 2
	done
	return 1
}

_vm_kvm_docker_compat() {
	command -v iptables > "/dev/null" 2>&1 || return 0
	_dc_br="${1:-}"
	[ -n "${_dc_br}" ] || _dc_br="$(_vm_virsh net-info default 2> "/dev/null" | awk '/^(Bridge|Ponte):/{print $2; exit}')"
	_dc_br="${_dc_br:-virbr0}"
	if ${ELEVATE:-} iptables -n -L DOCKER-USER > "/dev/null" 2>&1; then
		${ELEVATE:-} iptables -C DOCKER-USER -i "${_dc_br}" -j ACCEPT > "/dev/null" 2>&1 \
			|| ${ELEVATE:-} iptables -I DOCKER-USER -i "${_dc_br}" -j ACCEPT
		${ELEVATE:-} iptables -C DOCKER-USER -o "${_dc_br}" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT > "/dev/null" 2>&1 \
			|| ${ELEVATE:-} iptables -I DOCKER-USER -o "${_dc_br}" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
	fi
	${ELEVATE:-} iptables -t mangle -C POSTROUTING -o "${_dc_br}" -p udp --dport 68 -j CHECKSUM --checksum-fill > "/dev/null" 2>&1 \
		|| ${ELEVATE:-} iptables -t mangle -A POSTROUTING -o "${_dc_br}" -p udp --dport 68 -j CHECKSUM --checksum-fill > "/dev/null" 2>&1 || true
}

_vm_kvm_net_cleanup() {
	command -v iptables > "/dev/null" 2>&1 || return 0
	_nc_br="$1"
	${ELEVATE:-} iptables -D DOCKER-USER -i "${_nc_br}" -j ACCEPT 2> "/dev/null" || true
	${ELEVATE:-} iptables -D DOCKER-USER -o "${_nc_br}" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2> "/dev/null" || true
	${ELEVATE:-} iptables -t mangle -D POSTROUTING -o "${_nc_br}" -p udp --dport 68 -j CHECKSUM --checksum-fill 2> "/dev/null" || true
}

_vm_kvm_boot_arg() {
	case "$1" in
		fb|ob|ix|nb) printf '%s\n' "firmware=efi,firmware.feature0.name=secure-boot,firmware.feature0.enabled=no" ;;
		*)           printf '%s\n' "uefi" ;;
	esac
}

_KVM_SSH_IP=""
_vm_kvm_wait_ssh() {
	_kws_vm="$1"; _kws_user="$2"; _kws_max="${3:-45}"; _KVM_SSH_IP=""; _kws_i=0
	while [ "${_kws_i}" -lt "${_kws_max}" ]; do
		_kws_ip="$(_vm_virsh domifaddr "${_kws_vm}" 2> "/dev/null" | awk '$3=="ipv4"{print $4}' | cut -d/ -f1 | head -n 1 || true)"
		if [ -n "${_kws_ip}" ] && ssh -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new "${_kws_user}@${_kws_ip}" true > "/dev/null" 2>&1; then
			_KVM_SSH_IP="${_kws_ip}"; return 0
		fi
		sleep 2; _kws_i=$((_kws_i + 1))
	done
	return 1
}

_vm_kvm_wait_shutoff() {
	_kwo_vm="$1"; _kwo_max="${2:-30}"; _kwo_i=0
	while [ "${_kwo_i}" -lt "${_kwo_max}" ]; do
		case "$(_vm_virsh domstate "${_kwo_vm}" 2> "/dev/null" || true)" in
			"shut off"|"") return 0 ;;
		esac
		sleep 2; _kwo_i=$((_kwo_i + 1))
	done
	return 1
}

_vm_kvm_ensure_virtinst() {
	command -v virt-install > "/dev/null" 2>&1 && return 0
	_ui_step "Instalando virt-install ausente no host..."
	if command -v dnf > "/dev/null" 2>&1; then ${ELEVATE} dnf install -y virt-install
	elif command -v apt > "/dev/null" 2>&1; then ${ELEVATE} apt update && ${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt install -y virtinst
	elif command -v pacman > "/dev/null" 2>&1; then ${ELEVATE} pacman -S --noconfirm virt-install
	elif command -v apk > "/dev/null" 2>&1; then ${ELEVATE} apk add virt-install
	elif command -v zypper > "/dev/null" 2>&1; then ${ELEVATE} zypper install -y virt-install
	fi
	command -v virt-install > "/dev/null" 2>&1 || { _ui_err "virt-install não encontrado."; return 1; }
}

_vm_ensure_python3() {
	command -v python3 > "/dev/null" 2>&1 && return 0
	sh "${_setup_root}/common/cli/python-runtime.sh"
}

. "${_setup_root}/common/vm/cidata.sh"
