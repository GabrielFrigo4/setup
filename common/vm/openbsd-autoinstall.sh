#!/usr/bin/env sh
# ----------------------------------------------------------------
# Library: Official OpenBSD Zero-PTY PXE autoinstall(8) Engine
# ----------------------------------------------------------------
set -eu

_OB_PXE_DIR=""
_OB_DNSMASQ_PID=""
_OB_HTTP_PID=""

_ob_efi_filename() {
	case "${1:-amd64}" in
		arm64|aarch64) echo "BOOTAA64.EFI" ;;
		*)             echo "BOOTX64.EFI" ;;
	esac
}

_ob_prepare_pxe_dir() {
	_ob_dir="$1"
	_ob_bsdrd="$2"
	_ob_hostname="$3"
	_ob_user="$4"
	_ob_pubkey="$5"
	_ob_ip="$6"
	_ob_gw="$7"
	_ob_net_mode="${8:-static}"

	[ -f "${_ob_bsdrd}" ] || { _ui_err "OpenBSD bsd.rd ausente em '${_ob_bsdrd}'."; return 1; }
	_ob_arch="$(_vm_host_arch)"
	_ob_efi_name="$(_ob_efi_filename "${_ob_arch}")"
	_ob_efi_src="${_ob_bsdrd%-bsd.rd}-${_ob_efi_name}"
	[ -f "${_ob_efi_src}" ] || { _ui_err "OpenBSD ${_ob_efi_name} ausente em '${_ob_efi_src}'."; return 1; }

	mkdir -p "${_ob_dir}/tftp/etc" "${_ob_dir}/http"
	cp "${_ob_bsdrd}" "${_ob_dir}/tftp/bsd.rd"
	cp "${_ob_efi_src}" "${_ob_dir}/tftp/auto_install"
	cp "${_ob_efi_src}" "${_ob_dir}/tftp/${_ob_efi_name}"

	cat <<- 'EOF' >| "${_ob_dir}/tftp/etc/boot.conf"
		stty com0 115200
		set tty com0
		boot bsd.rd
	EOF

	_ob_ipv4_cfg="${_ob_ip}"
	[ "${_ob_net_mode}" = "dhcp" ] && _ob_ipv4_cfg="autoconf"

	{
		printf 'Change the default console to com0 = yes\n'
		printf 'Which speed should com0 use = 115200\n'
		printf 'System hostname = %s\n' "${_ob_hostname}"
		printf 'Which network interface do you wish to configure = vio0\n'
		printf 'IPv4 address for vio0 = %s\n' "${_ob_ipv4_cfg}"
		if [ "${_ob_net_mode}" != "dhcp" ]; then
			printf 'Netmask for vio0 = 255.255.255.0\n'
		fi
		printf 'IPv6 address for vio0 = none\n'
		printf 'Which network interface do you wish to configure = done\n'
		if [ "${_ob_net_mode}" != "dhcp" ]; then
			printf 'Default IPv4 route = %s\n' "${_ob_gw}"
			printf 'DNS domain name = local\n'
			printf 'DNS nameservers = 1.1.1.1\n'
		fi
		printf 'Password for root account = *************\n'
		printf 'Public ssh key for root account = %s\n' "${_ob_pubkey}"
		printf 'Start sshd(8) by default = yes\n'
		printf 'Do you expect to run the X Window System = no\n'
		printf 'Setup a user = %s\n' "${_ob_user}"
		printf 'Full name for user %s = %s\n' "${_ob_user}" "${_ob_user}"
		printf 'Password for user %s = *************\n' "${_ob_user}"
		printf 'Public ssh key for user %s = %s\n' "${_ob_user}" "${_ob_pubkey}"
		printf 'Allow root ssh login = prohibit-password\n'
		printf 'What timezone are you in = UTC\n'
		printf 'Which disk is the root disk = sd0\n'
		printf 'Encrypt the root disk with a = no\n'
		printf 'Use (W)hole disk MBR, whole disk (G)PT = gpt\n'
		printf 'Use (A)uto layout = a\n'
		printf 'Which disk do you wish to initialize = done\n'
		printf 'Location of sets = http\n'
		printf 'HTTP proxy URL = none\n'
		printf 'HTTP Server = cdn.openbsd.org\n'
		printf 'Set name(s) = -x* -game*\n'
		printf 'Set name(s) = done\n'
		printf 'Directory does not contain SHA256.sig. Continue without verification = no\n'
	} >| "${_ob_dir}/http/install.conf"
	chmod -R a+rX "${_ob_dir}"
}

_ob_pxe_server_stop() {
	if [ -n "${_OB_PXE_DIR:-}" ]; then
		for _pf in "${_OB_PXE_DIR}/http.pid" "${_OB_PXE_DIR}/dnsmasq.pid"; do
			if [ -f "${_pf}" ]; then
				_pid="$(cat "${_pf}" 2> "/dev/null" || true)"
				[ -n "${_pid}" ] && ${ELEVATE:-} kill "${_pid}" 2> "/dev/null" || true
			fi
		done
	fi
	if [ -n "${_OB_HTTP_PID:-}" ]; then
		${ELEVATE:-} kill "${_OB_HTTP_PID}" 2> "/dev/null" || true
		_OB_HTTP_PID=""
	fi
	if [ -n "${_OB_DNSMASQ_PID:-}" ]; then
		${ELEVATE:-} kill "${_OB_DNSMASQ_PID}" 2> "/dev/null" || true
		_OB_DNSMASQ_PID=""
	fi
	if [ -n "${_OB_PXE_DIR:-}" ] && [ -d "${_OB_PXE_DIR}" ]; then
		rm -rf "${_OB_PXE_DIR}" 2> "/dev/null" || ${ELEVATE:-} rm -rf "${_OB_PXE_DIR}" 2> "/dev/null" || true
		_OB_PXE_DIR=""
	fi
}

_ob_pxe_server_start() {
	_ob_dir="$1"
	_ob_gw="$2"
	_ob_ip="$3"
	_ob_if="${4:-vm-public}"
	_OB_PXE_DIR="${_ob_dir}"

	if ! command -v dnsmasq > "/dev/null" 2>&1; then
		if [ "${DETECTED_OS:-}" = "freebsd" ] && command -v pkg > "/dev/null" 2>&1; then
			_ui_sub "Instalando dnsmasq para servidor PXE/TFTP efêmero do OpenBSD..."
			${ELEVATE:-} pkg install -y dnsmasq > "/dev/null"
		else
			_ui_err "dnsmasq não encontrado (necessário para PXE/TFTP efêmero do autoinstall(8))."
			return 1
		fi
	fi

	${ELEVATE:-} dnsmasq \
		--no-daemon \
		--port=0 \
		--bind-interfaces \
		--interface="${_ob_if}" \
		--except-interface=lo \
		--dhcp-leasefile="${_ob_dir}/dnsmasq.leases" \
		--dhcp-range="${_ob_ip},${_ob_ip},255.255.255.0,1h" \
		--dhcp-option="option:router,${_ob_gw}" \
		--dhcp-option="option:dns-server,1.1.1.1" \
		--dhcp-boot="auto_install,autoinstall,${_ob_gw}" \
		--enable-tftp \
		--tftp-root="${_ob_dir}/tftp" \
		--pid-file="${_ob_dir}/dnsmasq.pid" \
		> "${_ob_dir}/dnsmasq.log" 2>&1 &
	_OB_DNSMASQ_PID=$!

	${ELEVATE:-} sh -c 'echo $$ > "$1"; exec env PYTHONDONTWRITEBYTECODE=1 python3 -B -m http.server 80 --bind "$2" --directory "$3"' \
		_ "${_ob_dir}/http.pid" "${_ob_gw}" "${_ob_dir}/http" \
		> "${_ob_dir}/http.log" 2>&1 &
	_OB_HTTP_PID=$!

	sleep 1
	if ! ${ELEVATE:-} kill -0 "${_OB_DNSMASQ_PID}" 2> "/dev/null" || ! ${ELEVATE:-} kill -0 "${_OB_HTTP_PID}" 2> "/dev/null"; then
		_ui_err "Falha ao subir servidor PXE/HTTP efêmero em ${_ob_if} (${_ob_gw})."
		[ -s "${_ob_dir}/dnsmasq.log" ] && cat "${_ob_dir}/dnsmasq.log" >&2 || true
		[ -s "${_ob_dir}/http.log" ] && cat "${_ob_dir}/http.log" >&2 || true
		_ob_pxe_server_stop
		return 1
	fi
	_ui_sub "Servidor PXE/TFTP + HTTP oficial ativo em ${_ob_gw} (${_ob_if}); aguardando autoinstall(8)..."
}
