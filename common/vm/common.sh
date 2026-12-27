#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Shared Zero-Touch VM Provisioning Helpers
# ----------------------------------------------------------------
set -eu

_vm_py_ok() {
	[ -n "${1:-}" ] && [ -x "${1:-}" ] && "$1" -B -c "import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)" > "/dev/null" 2>&1
}

_vm_find_python3() {
	for _vc in "$(command -v python3 2> "/dev/null" || true)" "$(command -v python 2> "/dev/null" || true)" "/ucrt64/bin/python3" "/ucrt64/bin/python" "/usr/bin/python3"; do
		_vm_py_ok "${_vc}" && { printf '%s\n' "${_vc}"; return 0; }
	done
	if [ "$(uname -s 2> "/dev/null" || true)" = "Darwin" ]; then
		_vb=""
		command -v brew > "/dev/null" 2>&1 && _vb="$(brew --prefix 2> "/dev/null" || true)"
		for _vc in \
			"${_vb:+${_vb}/bin/python3}" \
			"${_vb:+${_vb}/opt/python/libexec/bin/python3}" \
			"/opt/homebrew/bin/python3" \
			"/opt/homebrew/opt/python/libexec/bin/python3" \
			"/usr/local/bin/python3" \
			"/usr/local/opt/python/libexec/bin/python3"; do
			if _vm_py_ok "${_vc}"; then
				printf '%s\n' "${_vc}"
				return 0
			fi
		done
	fi
	return 1
}

_vm_ensure_python3() {
	_vp="$(_vm_find_python3 || true)"
	if [ -z "${_vp}" ]; then
		sh "${_setup_root}/common/cli/python-runtime.sh" >&2 || return 1
		_vp="$(_vm_find_python3 || true)"
	fi
	if [ -z "${_vp}" ]; then
		_vc="$(command -v python3 2> "/dev/null" || true)"
		_vv="ausente"
		[ -n "${_vc}" ] && _vv="$("${_vc}" -B -c "import sys; print('.'.join(map(str, sys.version_info[:3])))" 2> "/dev/null" || printf 'desconhecida')"
		_ui_err "python3 >= 3.11 requerido; encontrado ${_vv}."
		return 1
	fi
	_vd="$(dirname "${_vp}")"
	case ":${PATH:-}:" in
		":${_vd}:"*) ;;
		*) PATH="${_vd}${PATH:+:${PATH}}"; export PATH ;;
	esac
	_VM_PY="${_vp}"
	return 0
}

_vm_py() {
	_vm_ensure_python3 || return 1
	env PYTHONPATH="${_setup_root}/common/vm" PYTHONDONTWRITEBYTECODE=1 PYTHONUTF8=1 PYTHONIOENCODING=utf-8 PYTHON_LAZY_IMPORTS=all \
		${ALPINE_HOST_USER+"ALPINE_HOST_USER=${ALPINE_HOST_USER}"} ${ALPINE_VM_NAME+"ALPINE_VM_NAME=${ALPINE_VM_NAME}"} ${ANDROID_VM_NAME+"ANDROID_VM_NAME=${ANDROID_VM_NAME}"} ${ARCH_HOST_USER+"ARCH_HOST_USER=${ARCH_HOST_USER}"} ${ARCH_VM_NAME+"ARCH_VM_NAME=${ARCH_VM_NAME}"} ${ARTIX_HOST_USER+"ARTIX_HOST_USER=${ARTIX_HOST_USER}"} ${ARTIX_VM_NAME+"ARTIX_VM_NAME=${ARTIX_VM_NAME}"} ${CLICOLOR+"CLICOLOR=${CLICOLOR}"} ${DETECTED_OS+"DETECTED_OS=${DETECTED_OS}"} \
		${DETECTED_VIRT_ENV+"DETECTED_VIRT_ENV=${DETECTED_VIRT_ENV}"} ${DEVUAN_HOST_USER+"DEVUAN_HOST_USER=${DEVUAN_HOST_USER}"} ${DEVUAN_VM_NAME+"DEVUAN_VM_NAME=${DEVUAN_VM_NAME}"} ${FORCE_RAW_TTY+"FORCE_RAW_TTY=${FORCE_RAW_TTY}"} ${FREEBSD_HOST_IP+"FREEBSD_HOST_IP=${FREEBSD_HOST_IP}"} ${FREEBSD_HOST_USER+"FREEBSD_HOST_USER=${FREEBSD_HOST_USER}"} ${FREEBSD_IP+"FREEBSD_IP=${FREEBSD_IP}"} \
		${FREEBSD_USER+"FREEBSD_USER=${FREEBSD_USER}"} ${FREEBSD_VM_NAME+"FREEBSD_VM_NAME=${FREEBSD_VM_NAME}"} ${HOME+"HOME=${HOME}"} ${HYP_FORCE_INTERACTIVE+"HYP_FORCE_INTERACTIVE=${HYP_FORCE_INTERACTIVE}"} ${ILLUMOS_HOST_IP+"ILLUMOS_HOST_IP=${ILLUMOS_HOST_IP}"} \
		${ILLUMOS_HOST_USER+"ILLUMOS_HOST_USER=${ILLUMOS_HOST_USER}"} ${ILLUMOS_VM_NAME+"ILLUMOS_VM_NAME=${ILLUMOS_VM_NAME}"} ${LANG+"LANG=${LANG}"} ${LC_ALL+"LC_ALL=${LC_ALL}"} ${LC_RAW_TTY+"LC_RAW_TTY=${LC_RAW_TTY}"} \
		${LINUX_HOST_GATEWAY+"LINUX_HOST_GATEWAY=${LINUX_HOST_GATEWAY}"} ${LINUX_HOST_IP+"LINUX_HOST_IP=${LINUX_HOST_IP}"} ${LINUX_HOST_USER+"LINUX_HOST_USER=${LINUX_HOST_USER}"} ${LINUX_VM_NAME+"LINUX_VM_NAME=${LINUX_VM_NAME}"} ${LOCALAPPDATA+"LOCALAPPDATA=${LOCALAPPDATA}"} \
		${MACOS_HOST_IP+"MACOS_HOST_IP=${MACOS_HOST_IP}"} ${MACOS_HOST_USER+"MACOS_HOST_USER=${MACOS_HOST_USER}"} ${MACOS_IP+"MACOS_IP=${MACOS_IP}"} ${MACOS_USER+"MACOS_USER=${MACOS_USER}"} ${MACOS_VM_NAME+"MACOS_VM_NAME=${MACOS_VM_NAME}"} \
		${NETBSD_HOST_IP+"NETBSD_HOST_IP=${NETBSD_HOST_IP}"} ${NETBSD_HOST_USER+"NETBSD_HOST_USER=${NETBSD_HOST_USER}"} ${NETBSD_IP+"NETBSD_IP=${NETBSD_IP}"} ${NETBSD_USER+"NETBSD_USER=${NETBSD_USER}"} ${NETBSD_VM_NAME+"NETBSD_VM_NAME=${NETBSD_VM_NAME}"} \
		${NO_COLOR+"NO_COLOR=${NO_COLOR}"} ${NO_ICONS+"NO_ICONS=${NO_ICONS}"} ${OMNIOS_IP+"OMNIOS_IP=${OMNIOS_IP}"} ${OMNIOS_USER+"OMNIOS_USER=${OMNIOS_USER}"} ${OPENBSD_HOST_IP+"OPENBSD_HOST_IP=${OPENBSD_HOST_IP}"} \
		${OPENBSD_HOST_USER+"OPENBSD_HOST_USER=${OPENBSD_HOST_USER}"} ${OPENBSD_IP+"OPENBSD_IP=${OPENBSD_IP}"} ${OPENBSD_USER+"OPENBSD_USER=${OPENBSD_USER}"} ${OPENBSD_VM_NAME+"OPENBSD_VM_NAME=${OPENBSD_VM_NAME}"} ${PATH+"PATH=${PATH}"} \
		${RAW_TTY+"RAW_TTY=${RAW_TTY}"} ${ROCKY_HOST_USER+"ROCKY_HOST_USER=${ROCKY_HOST_USER}"} ${ROCKY_VM_NAME+"ROCKY_VM_NAME=${ROCKY_VM_NAME}"} ${SETUP_CPU_ARCH_OVERRIDE+"SETUP_CPU_ARCH_OVERRIDE=${SETUP_CPU_ARCH_OVERRIDE}"} ${SETUP_CPU_FLAGS_OVERRIDE+"SETUP_CPU_FLAGS_OVERRIDE=${SETUP_CPU_FLAGS_OVERRIDE}"} \
		${SHELL_CONTEXT+"SHELL_CONTEXT=${SHELL_CONTEXT}"} ${SHELL_VIRT_ENV_OVERRIDE+"SHELL_VIRT_ENV_OVERRIDE=${SHELL_VIRT_ENV_OVERRIDE}"} ${TERM+"TERM=${TERM}"} ${TZ+"TZ=${TZ}"} ${UI_FORCE_INTERACTIVE+"UI_FORCE_INTERACTIVE=${UI_FORCE_INTERACTIVE}"} \
		${UNIVERSAL_RAW_TTY+"UNIVERSAL_RAW_TTY=${UNIVERSAL_RAW_TTY}"} ${USER+"USER=${USER}"} ${USERPROFILE+"USERPROFILE=${USERPROFILE}"} ${VAULT_KEY_PATH+"VAULT_KEY_PATH=${VAULT_KEY_PATH}"} ${VIRTIO_WIN_ISO_URL+"VIRTIO_WIN_ISO_URL=${VIRTIO_WIN_ISO_URL}"} \
		${VM_CPUS+"VM_CPUS=${VM_CPUS}"} ${VM_DISK+"VM_DISK=${VM_DISK}"} ${VM_DISTRO+"VM_DISTRO=${VM_DISTRO}"} ${VM_GUI+"VM_GUI=${VM_GUI}"} ${VM_IMAGE_CACHE+"VM_IMAGE_CACHE=${VM_IMAGE_CACHE}"} \
		${VM_NOPASS+"VM_NOPASS=${VM_NOPASS}"} ${VM_RAM+"VM_RAM=${VM_RAM}"} ${VM_SERVER+"VM_SERVER=${VM_SERVER}"} ${VM_SSH_PUBKEY+"VM_SSH_PUBKEY=${VM_SSH_PUBKEY}"} ${WINDOWS_HOST_IP+"WINDOWS_HOST_IP=${WINDOWS_HOST_IP}"} \
		${WINDOWS_HOST_USER+"WINDOWS_HOST_USER=${WINDOWS_HOST_USER}"} ${WINDOWS_IP+"WINDOWS_IP=${WINDOWS_IP}"} ${WINDOWS_ISO_URL+"WINDOWS_ISO_URL=${WINDOWS_ISO_URL}"} ${WINDOWS_USER+"WINDOWS_USER=${WINDOWS_USER}"} ${WINDOWS_VM_NAME+"WINDOWS_VM_NAME=${WINDOWS_VM_NAME}"} \
		${WSL_DISTRO_NAME+"WSL_DISTRO_NAME=${WSL_DISTRO_NAME}"} ${WSL_INTEROP+"WSL_INTEROP=${WSL_INTEROP}"} ${XDG_CACHE_HOME+"XDG_CACHE_HOME=${XDG_CACHE_HOME}"} ${XDG_STATE_HOME+"XDG_STATE_HOME=${XDG_STATE_HOME}"} ${container+"container=${container}"} \
		"${_VM_PY:-python3}" -B -m _vm.cli "$@"
}

_vm_require_bare_metal() {
	_venv="${DETECTED_VIRT_ENV:-$(command -v _detect_virt_env > "/dev/null" 2>&1 && _detect_virt_env || echo "bare-metal")}"
	if [ "${_venv}" != "bare-metal" ]; then
		_ui_err "Operação '${1:-vm}' bloqueada: ambiente '${_venv}' detectado (VMs exigem bare-metal)."
		return 1
	fi
	return 0
}

_vm_host_arch()          { _vm_py defaults host-arch; }
_vm_find_ssh_pubkey()    { _vm_py defaults find-ssh-pubkey; }
_vm_default_user()       { _vm_py defaults default-user "${1:-}" "${2:-}"; }
_vm_default_ip()         { _vm_py defaults default-ip "${1:-}"; }
_vm_default_gw()         { _vm_py defaults default-gw; }
_vm_find_vault_key()     { _vm_py defaults find-vault-key; }
_vm_validate_share_dir() { _vm_py defaults validate-share-dir "${1:-}" "${2:-rw}"; }
_vm_image_cache_dir()    { _vm_py defaults image-cache-dir; }

. "${_setup_root}/common/vm/state.sh"
if [ -z "${ELEVATE+x}" ] && [ -f "${_setup_root:-}/core/elevate.sh" ]; then
	. "${_setup_root}/core/elevate.sh"
fi

_vm_mktemp_dir() {
	_vmt_base=""
	for _vmt_cand in "${TMPDIR:-}" "${TEMP:-}" "${TMP:-}" "/tmp"; do
		[ -n "${_vmt_cand}" ] || continue
		if command -v cygpath > "/dev/null" 2>&1; then
			case "${_vmt_cand}" in
				[A-Za-z]:*) _vmt_cand="$(cygpath -u "${_vmt_cand}" 2> "/dev/null" || printf '%s' "${_vmt_cand}")" ;;
			esac
		fi
		if [ -d "${_vmt_cand}" ] && [ -w "${_vmt_cand}" ]; then
			_vmt_base="${_vmt_cand}"
			break
		fi
	done
	[ -n "${_vmt_base}" ] || _vmt_base="/tmp"
	_vmt_tpl="${_vmt_base%/}/vm.XXXXXX"
	[ "${_vmt_base}" = "/" ] && _vmt_tpl="/vm.XXXXXX"
	_vmt_dir="$(mktemp -d "${_vmt_tpl}" 2> "/dev/null" || true)"
	if [ -z "${_vmt_dir}" ] || [ ! -d "${_vmt_dir}" ]; then
		_ui_err "Falha ao criar diretório temporário seguro (base='${_vmt_base}')."
		return 1
	fi
	printf '%s\n' "${_vmt_dir}"
}

. "${_setup_root}/common/vm/ssh-helpers.sh"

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

_vm_kvm_os_variant() {
	_kov_pat=""
	case "$1" in ob) _kov_pat='^openbsd[0-9]' ;; fb) _kov_pat='^freebsd[0-9]' ;; nb) _kov_pat='^netbsd[0-9]' ;; lx) _kov_pat='^debian[0-9]' ;; esac
	if [ -n "${_kov_pat}" ] && command -v osinfo-query > "/dev/null" 2>&1; then
		_kov_id="$(osinfo-query os -f short-id 2> "/dev/null" | awk '{print $1}' | grep -E "${_kov_pat}" | sort -V | tail -n 1 || true)"
		[ -n "${_kov_id}" ] && { printf '%s\n' "${_kov_id}"; return 0; }
	fi
	printf '%s\n' "generic"
}

_vm_kvm_boot_arg() {
	case "$1" in
		fb|ob|ix|nb) printf '%s\n' "firmware=efi,firmware.feature0.name=secure-boot,firmware.feature0.enabled=no" ;;
		lx)
			_lk_d="${2:-${VM_DISTRO:-}}"
			if [ "${_lk_d}" = "alpine" ] || [ "${_lk_d}" = "artix" ] || [ "${_lk_d}" = "devuan" ]; then
				printf '%s\n' "firmware=efi,firmware.feature0.name=secure-boot,firmware.feature0.enabled=no"
			else
				printf '%s\n' "uefi"
			fi
			;;
		*) printf '%s\n' "uefi" ;;
	esac
}

_KVM_SSH_IP=""
_vm_kvm_wait_ssh() {
	_kws_vm="$1"; _kws_user="$2"; _kws_max="${3:-45}"; _KVM_SSH_IP=""; _kws_i=0
	while [ "${_kws_i}" -lt "${_kws_max}" ]; do
		_kws_ip="$(_vm_virsh domifaddr "${_kws_vm}" 2> "/dev/null" | awk '$3=="ipv4"{print $4}' | cut -d/ -f1 | head -n 1 || true)"
		if [ -n "${_kws_ip}" ] && ssh -x -o ForwardX11=no -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o GlobalKnownHostsFile=/dev/null -o LogLevel=ERROR "${_kws_user}@${_kws_ip}" true > "/dev/null" 2>&1; then _KVM_SSH_IP="${_kws_ip}"; return 0; fi
		_kws_st="$(_vm_virsh domstate "${_kws_vm}" 2> "/dev/null" || true)"
		case "${_kws_st}" in "shut off"|"") _ui_err "VM '${_kws_vm}' parou durante boot."; return 1 ;; esac
		[ "${_kws_i}" -gt 0 ] && [ $((_kws_i % 8)) -eq 0 ] && _ui_sub "Aguardando SSH em '${_kws_vm}' [$((_kws_i * 2))s]: ip=${_kws_ip:-sem-dhcp}"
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
	elif command -v apt-get > "/dev/null" 2>&1; then ${ELEVATE} apt-get update -qq && ${ELEVATE} env DEBIAN_FRONTEND=noninteractive apt-get install -y virtinst
	elif command -v pacman > "/dev/null" 2>&1; then ${ELEVATE} pacman -S --noconfirm virt-install
	elif command -v apk > "/dev/null" 2>&1; then ${ELEVATE} apk add virt-install
	elif command -v zypper > "/dev/null" 2>&1; then ${ELEVATE} zypper install -y virt-install
	fi
	command -v virt-install > "/dev/null" 2>&1 || { _ui_err "virt-install não encontrado."; return 1; }
}

. "${_setup_root}/common/vm/cidata.sh"
