#!/usr/bin/env sh
# ----------------------------------------------------------------
# Module: Virtualization & Anti-Nesting Detection
# ----------------------------------------------------------------
set -eu

_setup_is_wsl() {
	[ -n "${WSL_DISTRO_NAME:-}" ] || [ -n "${WSL_INTEROP:-}" ] && return 0
	if [ -r "/proc/version" ]; then
		_pv=""
		read -r _pv < "/proc/version" 2> "/dev/null" || true
		case "${_pv}" in *[Mm]icrosoft*|*WSL*) return 0 ;; esac
	fi
	return 1
}

_setup_is_container() {
	[ "${SHELL_CONTEXT:-}" = "container" ] && return 0
	if [ -f "/.dockerenv" ] || [ -f "/run/.containerenv" ] || [ -f "/run/host/container-manager" ] || [ -n "${container:-}" ]; then
		return 0
	fi
	case "$(_detect_os)" in
		freebsd) [ "$(sysctl -n security.jail.jailed 2> "/dev/null" || echo 0)" = "1" ] && return 0 ;;
		linux)
			if [ -r "/proc/1/cgroup" ] && grep -Eq '(docker|kubepods|lxc|podman|containerd|libpod)' "/proc/1/cgroup" 2> "/dev/null"; then return 0; fi
			if command -v systemd-detect-virt > "/dev/null" 2>&1 && systemd-detect-virt -c > "/dev/null" 2>&1; then return 0; fi
			;;
		illumos)
			command -v zonename > "/dev/null" 2>&1 && [ "$(zonename 2> "/dev/null" || echo global)" != "global" ] && return 0
			;;
	esac
	return 1
}

_setup_is_vm() {
	_os="$(_detect_os)"
	_dmi=""
	case "${_os}" in
		freebsd)
			case "$(sysctl -n kern.vm_guest 2> "/dev/null" || echo none)" in ""|none) return 1 ;; *) return 0 ;; esac
			;;
		macos)
			[ "$(sysctl -n kern.hv_vmm_present 2> "/dev/null" || echo 0)" = "1" ] && return 0
			;;
		linux)
			command -v systemd-detect-virt > "/dev/null" 2>&1 && systemd-detect-virt -v > "/dev/null" 2>&1 && return 0
			for _f in /sys/class/dmi/id/product_name /sys/class/dmi/id/sys_vendor /sys/class/dmi/id/bios_vendor; do
				[ -r "${_f}" ] || continue
				read -r _v < "${_f}" 2> "/dev/null" || _v=""
				_dmi="${_dmi} ${_v}"
			done
			case "${_dmi}" in
				*BHYVE*|*bhyve*|*QEMU*|*KVM*|*VirtualBox*|*VMware*|*Hyper-V*|*"Virtual Machine"*|*OpenBSD*|*VMM*|*Xen*|*Bochs*|*Parallels*) return 0 ;;
			esac
			[ -r "/proc/cpuinfo" ] && grep -qw "hypervisor" "/proc/cpuinfo" 2> "/dev/null" && return 0
			;;
		openbsd)
			_dmi="$(sysctl -n hw.vendor hw.product 2> "/dev/null" || true)"
			case "${_dmi}" in *QEMU*|*BHYVE*|*bhyve*|*KVM*|*VMware*|*VirtualBox*|*Hyper-V*|*OpenBSD*|*VMM*|*Xen*|*Bochs*) return 0 ;; esac
			;;
		netbsd)
			_dmi="$(sysctl -n machdep.hypervisor machdep.dmi.system-vendor machdep.dmi.system-product 2> "/dev/null" || true)"
			case "${_dmi}" in *QEMU*|*BHYVE*|*bhyve*|*KVM*|*NVMM*|*VMware*|*VirtualBox*|*Hyper-V*|*Xen*|*Bochs*) return 0 ;; esac
			;;
		windows)
			for _f in SystemManufacturer SystemProductName; do
				_v="$(tr -cd '[:print:]' < "/proc/registry/HKEY_LOCAL_MACHINE/HARDWARE/DESCRIPTION/System/BIOS/${_f}" 2> "/dev/null" || true)"
				_dmi="${_dmi} ${_v}"
			done
			case "${_dmi}" in *QEMU*|*BHYVE*|*bhyve*|*KVM*|*VMware*|*VirtualBox*|*"Virtual Machine"*|*Xen*|*Bochs*) return 0 ;; esac
			;;
	esac
	return 1
}

_detect_virt_env() {
	if [ -n "${SHELL_VIRT_ENV_OVERRIDE:-}" ]; then
		echo "${SHELL_VIRT_ENV_OVERRIDE}"
		return 0
	fi
	if _setup_is_wsl; then echo "wsl"
	elif _setup_is_container; then echo "container"
	elif _setup_is_vm; then echo "vm"
	else echo "bare-metal"; fi
}
