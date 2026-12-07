#!/usr/bin/env sh
# ----------------------------------------------------------------
# Module: Platform & Package Manager Detection
# ----------------------------------------------------------------
set -eu

### ================================
### OPERATING SYSTEM DETECTION
### ================================
_detect_os() {
	case "$(uname -s 2> "/dev/null" || echo "unknown")" in
		Linux*)                        echo "linux" ;;
		FreeBSD*)                      echo "freebsd" ;;
		DragonFly*)                    echo "dragonfly" ;;
		OpenBSD*)                      echo "openbsd" ;;
		NetBSD*)                       echo "netbsd" ;;
		SunOS*)                        echo "illumos" ;;
		Darwin*)                       echo "macos" ;;
		MINGW*|CYGWIN*|MSYS*|Windows*) echo "windows" ;;
		*)                             echo "unknown" ;;
	esac
}

### ================================
### DISTRIBUTION DETECTION
### ================================
_detect_distro() {
	_os="$(_detect_os)"
	if [ "${_os}" = "linux" ]; then
		if [ -f "/etc/os-release" ]; then
			_distro_id="$(grep '^ID=' "/etc/os-release" 2> "/dev/null" | cut -d= -f2 | tr -d '"')"
			echo "${_distro_id:-generic}"
		elif [ -f "/etc/arch-release" ]; then
			echo "arch"
		elif [ -f "/etc/debian_version" ]; then
			echo "debian"
		elif [ -f "/etc/fedora-release" ]; then
			echo "fedora"
		elif [ -f "/etc/alpine-release" ]; then
			echo "alpine"
		elif [ -f "/etc/void-release" ]; then
			echo "void"
		else
			echo "generic"
		fi
	elif [ "${_os}" = "freebsd" ] || [ "${_os}" = "dragonfly" ]; then
		if [ -f "/etc/os-release" ]; then
			_distro_id="$(grep '^ID=' "/etc/os-release" 2> "/dev/null" | cut -d= -f2 | tr -d '"')"
			echo "${_distro_id:-${_os}}"
		elif [ -f "/etc/ghostbsd-version" ] || [ -f "/usr/local/etc/ghostbsd-version" ]; then
			echo "ghostbsd"
		elif [ -f "/etc/nomadbsd-version" ]; then
			echo "nomadbsd"
		else
			echo "${_os}"
		fi
	elif [ "${_os}" = "windows" ]; then
		if [ -n "${MSYSTEM:-}" ]; then
			echo "msys2"
		else
			echo "windows"
		fi
	else
		echo "${_os}"
	fi
}

### ================================
### PACKAGE MANAGER DETECTION
### ================================
_detect_pkg_mgr() {
	_os="$(_detect_os)"
	case "${_os}" in
		freebsd|dragonfly)
			if command -v pkg > "/dev/null" 2>&1; then
				echo "pkg"
			else
				echo "unknown"
			fi
			;;
		openbsd)
			if command -v pkg_add > "/dev/null" 2>&1; then
				echo "pkg_add"
			else
				echo "unknown"
			fi
			;;
		netbsd)
			if command -v pkgin > "/dev/null" 2>&1; then
				echo "pkgin"
			elif command -v pkg_add > "/dev/null" 2>&1; then
				echo "pkg_add"
			else
				echo "unknown"
			fi
			;;
		illumos)
			if command -v pkg > "/dev/null" 2>&1; then
				echo "ips"
			elif command -v pkgin > "/dev/null" 2>&1; then
				echo "pkgin"
			else
				echo "unknown"
			fi
			;;
		macos)
			if command -v brew > "/dev/null" 2>&1; then
				echo "brew"
			else
				echo "unknown"
			fi
			;;
		windows)
			if command -v pacman > "/dev/null" 2>&1; then
				echo "pacman"
			elif command -v winget.exe > "/dev/null" 2>&1 || command -v winget > "/dev/null" 2>&1; then
				echo "winget"
			else
				echo "unknown"
			fi
			;;
		linux)
			if command -v dnf > "/dev/null" 2>&1; then
				echo "dnf"
			elif command -v apt > "/dev/null" 2>&1; then
				echo "apt"
			elif command -v pacman > "/dev/null" 2>&1; then
				echo "pacman"
			elif command -v zypper > "/dev/null" 2>&1; then
				echo "zypper"
			elif command -v apk > "/dev/null" 2>&1; then
				echo "apk"
			elif command -v xbps-install > "/dev/null" 2>&1; then
				echo "xbps"
			elif command -v tdnf > "/dev/null" 2>&1; then
				echo "tdnf"
			elif command -v emerge > "/dev/null" 2>&1; then
				echo "emerge"
			elif command -v nixos-rebuild > "/dev/null" 2>&1; then
				echo "nix"
			elif command -v eopkg > "/dev/null" 2>&1; then
				echo "eopkg"
			elif command -v guix > "/dev/null" 2>&1; then
				echo "guix"
			elif command -v opkg > "/dev/null" 2>&1; then
				echo "opkg"
			else
				echo "unknown"
			fi
			;;
		*)
			echo "unknown"
			;;
	esac
}

### ================================
### DISTRO FAMILY DETECTION
### ================================
_detect_distro_family() {
	_os="$(_detect_os)"
	_distro="$(_detect_distro)"
	_pkg="$(_detect_pkg_mgr)"

	case "${_os}" in
		freebsd|dragonfly|openbsd|netbsd|macos|illumos) echo "${_os}"; return 0 ;;
		windows) echo "${_distro}"; return 0 ;;
	esac

	case "${_distro}" in
		debian|devuan|ubuntu|kubuntu|xubuntu|lubuntu|linuxmint|mint|pop|raspbian|kali|parrot|mx|zorin|elementary|neon) echo "debian"; return 0 ;;
		arch|archarm|cachyos|endeavouros|manjaro|artix|garuda|arcolinux|steamos) echo "arch"; return 0 ;;
		fedora|rhel|centos|rocky|almalinux|alma|nobara|ol|amzn|azurelinux|mariner|bazzite) echo "redhat"; return 0 ;;
		alpine) echo "alpine"; return 0 ;;
		opensuse*|suse*|sles) echo "suse"; return 0 ;;
		void) echo "void"; return 0 ;;
	esac

	if [ -f "/etc/os-release" ]; then
		_id_like="$(grep '^ID_LIKE=' "/etc/os-release" 2> "/dev/null" | cut -d= -f2 | tr -d '"' || true)"
		case " ${_id_like} " in
			*" debian "*|*" ubuntu "*)            echo "debian"; return 0 ;;
			*" arch "*)                          echo "arch"; return 0 ;;
			*" fedora "*|*" rhel "*|*" centos "*) echo "redhat"; return 0 ;;
			*" suse "*)                          echo "suse"; return 0 ;;
		esac
	fi

	case "${_pkg}" in
		apt) echo "debian" ;; pacman) echo "arch" ;; dnf|tdnf) echo "redhat" ;;
		apk) echo "alpine" ;; zypper) echo "suse" ;; xbps) echo "void" ;; *) echo "${_distro}" ;;
	esac
}

### ================================
### CONSOLE FONT DETECTION
### ================================
_detect_console_font() {
	_os="$(_detect_os)"
	_height=0

	if [ "${_os}" = "linux" ]; then
		for _card in /sys/class/drm/card*-*; do
			[ -f "${_card}/status" ] || continue
			if [ "$(cat "${_card}/status" 2> "/dev/null")" = "connected" ] && [ -f "${_card}/modes" ]; then
				read -r _mode < "${_card}/modes"
				_h="${_mode#*x}"
				_h="${_h%%[^0-9]*}"
				[ -n "${_h}" ] && [ "${_h}" -gt "${_height}" ] && _height="${_h}"
			fi
		done
		if [ "${_height}" -eq 0 ] && [ -f "/sys/class/graphics/fb0/virtual_size" ]; then
			_fb_h="$(cut -d, -f2 "/sys/class/graphics/fb0/virtual_size" 2> "/dev/null" || true)"
			[ -n "${_fb_h}" ] && _height="${_fb_h}"
		fi
	elif [ "${_os}" = "freebsd" ]; then
		_mode="$(sysctl -n kern.vt.fb.default_mode 2> "/dev/null" || kenv -q kern.vt.fb.default_mode 2> "/dev/null" || true)"
		if [ -n "${_mode}" ]; then
			_h="${_mode#*x}"
			_h="${_h%%[^0-9]*}"
			[ -n "${_h}" ] && _height="${_h}"
		fi
		if [ "${_height}" -eq 0 ]; then
			_h="$({ dmesg 2> "/dev/null" || cat "/var/run/dmesg.boot" 2> "/dev/null" || true; } | grep -E "VT\(|drm|fb|mode|resolution" | grep -Eo "[0-9]{3,4}x[0-9]{3,4}" | tail -n 1 | cut -d'x' -f2 || true)"
			[ -n "${_h}" ] && _height="${_h}"
		fi
	fi

	if [ "${_height}" -ge 2160 ]; then
		if [ "${SPLEEN_DENSE:-0}" = "1" ]; then
			echo "spleen-16x32"
		else
			echo "spleen-32x64"
		fi
	elif [ "${_height}" -ge 1440 ]; then
		echo "spleen-16x32"
	elif [ "${_height}" -ge 1080 ]; then
		echo "spleen-12x24"
	else
		echo "spleen-8x16"
	fi
}

_detect_core_dir="${_setup_root:-${_repo_root:-${SETUP_DIR:-.}}}/core"
[ -f "${_detect_core_dir}/virt.sh" ] && . "${_detect_core_dir}/virt.sh"
DETECTED_OS="$(_detect_os)"
DETECTED_DISTRO="$(_detect_distro)"
DETECTED_DISTRO_FAMILY="$(_detect_distro_family)"
DETECTED_PKG_MGR="$(_detect_pkg_mgr)"
DETECTED_CONSOLE_FONT="$(_detect_console_font)"
DETECTED_VIRT_ENV="$(command -v _detect_virt_env > "/dev/null" 2>&1 && _detect_virt_env || echo "bare-metal")"
export DETECTED_OS DETECTED_DISTRO DETECTED_DISTRO_FAMILY DETECTED_PKG_MGR DETECTED_CONSOLE_FONT DETECTED_VIRT_ENV
