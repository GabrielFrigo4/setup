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
		_ob_tz="${TZ:-}"; _ob_tz="${_ob_tz#:}"
		[ -z "${_ob_tz}" ] && [ -L /etc/localtime ] && { _ob_lt="$(readlink /etc/localtime 2> "/dev/null" || true)"; case "${_ob_lt}" in *zoneinfo/*) _ob_tz="${_ob_lt#*zoneinfo/}" ;; esac; }
		printf 'What timezone are you in = %s\n' "${_ob_tz:-UTC}"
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
				[ -n "${_pid}" ] && { [ -n "${ELEVATE:-}" ] && ${ELEVATE} kill "${_pid}" 2> "/dev/null" || _kill_pid "${_pid}" 2> "/dev/null" || true; }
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
	if [ -n "${_OB_PXE_DIR:-}" ] && [ "${_OB_PXE_DIR}" != "/" ] && [ -d "${_OB_PXE_DIR}" ]; then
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
			${ELEVATE:-} pkg install -y dns/dnsmasq > "/dev/null"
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

_ob_console_capture_stop() {
	if [ -n "${_OB_CONSOLE_PID:-}" ]; then
		${ELEVATE:-} kill "${_OB_CONSOLE_PID}" > "/dev/null" 2>&1 || true
		_OB_CONSOLE_PID=""
	fi
	if [ -n "${_OB_CONSOLE_LOG:-}" ]; then
		rm -f "${_OB_CONSOLE_LOG}" 2> "/dev/null" || true
		_OB_CONSOLE_LOG=""
	fi
}

_ob_bhyve_autoinstall() {
	_ob_vm_name="$1"
	_ob_img="$2"
	_ob_user="$3"
	_ob_pubkey="$4"
	_ob_ip="$5"
	_ob_gw="$6"

	_pxe_dir="$(_vm_mktemp_dir)" || return 1
	[ -n "${_pxe_dir}" ] && [ "${_pxe_dir}" != "/" ] && [ -d "${_pxe_dir}" ] || { _ui_err "Diretório temporário PXE inválido: '${_pxe_dir}'."; return 1; }
	_OB_PXE_DIR="${_pxe_dir}"
	_OB_CONSOLE_LOG="${_pxe_dir}/console.log"
	_OB_CONSOLE_PID=""
	trap '_ob_console_capture_stop; _ob_pxe_server_stop' EXIT INT TERM
	_ob_prepare_pxe_dir "${_pxe_dir}" "${_ob_img}" "${_ob_vm_name}" "${_ob_user}" "${_ob_pubkey}" "${_ob_ip}" "${_ob_gw}" "static"
	_ob_pxe_server_start "${_pxe_dir}" "${_ob_gw}" "${_ob_ip}" "vm-public"
	${ELEVATE} vm start "${_ob_vm_name}"
	${ELEVATE} env PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import os, sys, time, tty
dev, log = sys.argv[1], sys.argv[2]
for _ in range(30):
    if os.path.exists(dev): break
    time.sleep(0.2)
if not os.path.exists(dev): sys.exit(0)
fd = os.open(dev, os.O_RDONLY | os.O_NOCTTY)
try: tty.setraw(fd)
except Exception: pass
with open(log, "ab", buffering=0) as out:
    while True:
        chunk = os.read(fd, 4096)
        if not chunk: break
        out.write(chunk)
' "/dev/nmdm-${_ob_vm_name}.1B" "${_OB_CONSOLE_LOG}" > "/dev/null" 2>&1 &
	_OB_CONSOLE_PID=$!
	_ui_sub "OpenBSD autoinstall(8) em andamento via PXE/HTTP (zero PTY; aguarde o reboot automático)..."
	_ob_w=0
	while [ "${_ob_w}" -lt 60 ]; do
		if [ -f "${_pxe_dir}/http.log" ] && grep -q '"GET /install\.conf' "${_pxe_dir}/http.log" 2> "/dev/null"; then
			sleep 2
			_ob_pxe_server_stop
			break
		fi
		sleep 1
		_ob_w=$((_ob_w + 1))
	done
	if ! _wait_bhyve_ssh "root" "${_ob_ip}" 480; then
		_ui_err "OpenBSD autoinstall(8) não concluiu via SSH em ${_ob_ip} dentro do tempo limite."
		[ -s "${_pxe_dir}/dnsmasq.log" ] && { _ui_warn "--- dnsmasq.log (tail) ---"; tail -n 20 "${_pxe_dir}/dnsmasq.log" >&2 || true; }
		[ -s "${_pxe_dir}/http.log" ] && { _ui_warn "--- http.log (tail) ---"; tail -n 20 "${_pxe_dir}/http.log" >&2 || true; }
		[ -s "${_OB_CONSOLE_LOG}" ] && { _ui_warn "--- console.log (tail) ---"; tr -d '\r' < "${_OB_CONSOLE_LOG}" | tail -n 35 >&2 || true; }
		_ob_console_capture_stop
		_ob_pxe_server_stop
		return 1
	fi
	_ob_console_capture_stop
	_ob_pxe_server_stop
	_vm_postboot_openbsd "${_ob_user}" "${_ob_ip}" 22 || true
}

_ob_kvm_wait_install() {
	_okw_vm="$1"; _okw_pxe="$2"; _okw_max="${3:-450}"; _KVM_SSH_IP=""; _okw_i=0; _okw_slow=0; _okw_log="${_okw_pxe}/console.log"
	_okw_tty="$(_vm_virsh ttyconsole "${_okw_vm}" 2> "/dev/null" | head -n 1 || true)"
	[ -n "${_okw_tty}" ] && [ -e "${_okw_tty}" ] && { ${ELEVATE:-} env PYTHONDONTWRITEBYTECODE=1 python3 -B -c 'import os,sys,tty; fd=os.open(sys.argv[1],os.O_RDONLY|os.O_NOCTTY); (tty.setraw(fd) if hasattr(tty,"setraw") else None); out=open(sys.argv[2],"ab",0); [out.write(c) for c in iter(lambda:os.read(fd,4096),b"")]' "${_okw_tty}" "${_okw_log}" > "/dev/null" 2>&1 & _OB_CONSOLE_PID=$!; }
	_ui_sub "Aguardando OpenBSD autoinstall(8) via PXE/HTTP (timeout=$((_okw_max * 2))s; SETUP_OB_TIMEOUT ou virsh console ${_okw_vm})..."
	while [ "${_okw_i}" -lt "${_okw_max}" ]; do
		_okw_ip="$(_vm_virsh domifaddr "${_okw_vm}" 2> "/dev/null" | awk '$3=="ipv4"{print $4}' | cut -d/ -f1 | head -n 1 || true)"
		[ -n "${_okw_ip}" ] && ssh -x -o ForwardX11=no -o BatchMode=yes -o ConnectTimeout=2 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o GlobalKnownHostsFile=/dev/null -o LogLevel=ERROR "root@${_okw_ip}" true > "/dev/null" 2>&1 && { _ob_console_capture_stop; _KVM_SSH_IP="${_okw_ip}"; return 0; }
		_okw_st="$(_vm_virsh domstate "${_okw_vm}" 2> "/dev/null" || true)"
		case "${_okw_st}" in "shut off"|"") _ob_console_capture_stop; _ui_err "VM OpenBSD '${_okw_vm}' parou durante o autoinstall(8)."; return 1 ;; esac
		_okw_sec=$((_okw_i * 2)); _okw_cfg="aguardando"
		[ -s "${_okw_pxe}/http.log" ] && grep -q 'install\.conf' "${_okw_pxe}/http.log" 2> "/dev/null" && _okw_cfg="baixado"
		if [ "${_okw_i}" -gt 0 ] && [ $((_okw_i % 8)) -eq 0 ]; then
			_okw_tail="$(tr '\r' '\n' < "${_okw_log}" 2> "/dev/null" | grep -v '^[[:space:]]*$' | tail -n 1 | cut -c1-80 || true)"
			_ui_sub "OpenBSD '${_okw_vm}' [${_okw_sec}s]: estado=${_okw_st:-?}, ip=${_okw_ip:-sem-dhcp}, install.conf=${_okw_cfg}${_okw_tail:+ | ${_okw_tail}}"
			[ "${_okw_slow}" -eq 0 ] && [ "${_okw_sec}" -ge 180 ] && [ "${_okw_cfg}" = "baixado" ] && { _okw_slow=1; _ui_warn "Mirror OpenBSD lento (cdn.openbsd.org); aguarde ou ajuste SETUP_OB_TIMEOUT."; }
		fi
		[ "${_okw_sec}" -ge 128 ] && [ "${_okw_cfg}" != "baixado" ] && { _ob_console_capture_stop; _ui_err "OpenBSD '${_okw_vm}' não baixou install.conf em 128s (verifique firewalld/SELinux ou 'virsh console ${_okw_vm}')."; return 1; }
		sleep 2; _okw_i=$((_okw_i + 1))
	done
	[ -s "${_okw_log}" ] && { _ui_warn "--- OpenBSD console.log (tail) ---"; tr '\r' '\n' < "${_okw_log}" | tail -n 20 >&2 || true; }
	_ob_console_capture_stop; _ui_err "OpenBSD autoinstall(8) não respondeu via SSH em '${_okw_vm}' dentro do tempo limite."; return 1
}
