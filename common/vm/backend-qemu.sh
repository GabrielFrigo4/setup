#!/usr/bin/env sh
# ----------------------------------------------------------------
# Backend: QEMU VM Lifecycle (WHPX, HVF, NVMM, KVM)
# ----------------------------------------------------------------
set -eu

_setup_root="$(cd "$(dirname "$0")/../.." && pwd)"
. "${_setup_root}/core/ui.sh"
. "${_setup_root}/core/elevate.sh"
. "${_setup_root}/core/detect.sh"
. "${_setup_root}/common/vm/common.sh"
. "${_setup_root}/common/vm/qemu-helpers.sh"
. "${_setup_root}/common/vm/qemu-launch.sh"
. "${_setup_root}/common/vm/openbsd-autoinstall.sh"
. "${_setup_root}/common/vm/windows-unattend.sh"

_vm_require_bare_metal "qemu" || exit 1

_action="${1:-}"
_vm_name="${2:-}"
[ "$#" -ge 2 ] && shift 2 || { _ui_err "Uso: backend-qemu.sh <create|start|stop|restart|status|console|ensure|ip|port|snapshot|destroy> <nome>"; exit 1; }

_vms_root="${XDG_DATA_HOME:-${HOME}/.local/share}/vms"
_vm_dir="${_vms_root}/${_vm_name}"
_arch="$(_vm_host_arch)"
_os="$(_detect_os)"

_qemu_bin() {
	_qb_base="qemu-system-x86_64"
	[ "${_arch}" = "arm64" ] && _qb_base="qemu-system-aarch64"
	_resolve_qemu_tool "${_qb_base}"
}

_qemu_accel() {
	_qbin_chk="$(_qemu_bin)"
	[ "${VM_ALLOW_TCG:-0}" = "1" ] && { _ui_warn "Executando QEMU em emulação por software TCG (opt-in explícito)." >&2; echo "tcg"; return 0; }
	case "${_os}" in
		macos)  echo "hvf" ;;
		netbsd) echo "nvmm" ;;
		linux)  echo "kvm" ;;
		windows)
			if "${_qbin_chk}" -accel help 2> "/dev/null" | grep -qi "whpx"; then
				echo "whpx"
				return 0
			fi
			if [ "${VM_ALLOW_TCG:-}" = "0" ]; then
				_ui_err "Aceleração WHPX indisponível no QEMU. Ative com: DISM /online /Enable-Feature /FeatureName:HypervisorPlatform /All /NoRestart (ou passe --tcg / VM_ALLOW_TCG=1)." >&2
				return 1
			fi
			_ui_warn "Aceleração WHPX indisponível no QEMU; aplicando fallback para '-accel tcg'. Ative WHPX com: DISM /online /Enable-Feature /FeatureName:HypervisorPlatform /All /NoRestart." >&2
			echo "tcg"
			return 0 ;;
		*) _ui_err "Nenhum acelerador de hardware suportado para '${_os}' (fallback silencioso para TCG desativado; passe --tcg ou VM_ALLOW_TCG=1)." >&2; return 1 ;;
	esac
}

_default_port() {
	case "${1:-lx}" in lx) echo "2222" ;; fb) echo "2223" ;; ob) echo "2224" ;; nb) echo "2225" ;; ix) echo "2226" ;; *) echo "2229" ;; esac
}

_alloc_free_port() {
	_afp_start="$1"
	_afp_end="$2"
	_afp_py="$(command -v python3 2> "/dev/null" || command -v python 2> "/dev/null" || echo "python3")"
	"${_afp_py}" -B -c '
import glob, os, re, socket, sys

start, end, vms_root, self_dir = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3], os.path.abspath(sys.argv[4])
used = set()
pat = re.compile(r"^(?:VM_SSH_PORT|VM_SERIAL_PORT|ssh_port|serial_port)\s*=\s*\"?(\d+)\"?\s*$")
for path in glob.glob(os.path.join(vms_root, "*", "*")):
    base = os.path.basename(path)
    if base not in ("vm.conf", "vm.env", "serial.port"):
        continue
    if os.path.abspath(os.path.dirname(path)) == self_dir:
        continue
    try:
        with open(path, "r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                s = line.strip()
                if base == "serial.port" and s.isdigit():
                    used.add(int(s))
                else:
                    m = pat.match(s)
                    if m:
                        used.add(int(m.group(1)))
    except OSError:
        pass
for port in range(start, end + 1):
    if port in used:
        continue
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        sock.bind(("127.0.0.1", port))
        print(port)
        sys.exit(0)
    except OSError:
        pass
    finally:
        sock.close()
sys.exit(1)
' "${_afp_start}" "${_afp_end}" "${_vms_root}" "${_vm_dir}"
}

_read_cfg() {
	_cfg_conf_ssh=""
	_cfg_conf_ser=""
	_cfg_conf_iso=""
	if [ -f "${_vm_dir}/vm.conf" ]; then
		_cfg_conf_ssh="$(awk -F= '/^ssh_port=/{gsub(/["[:space:]]/,"",$2); print $2; exit}' "${_vm_dir}/vm.conf" 2> "/dev/null" || true)"
		_cfg_conf_ser="$(awk -F= '/^serial_port=/{gsub(/["[:space:]]/,"",$2); print $2; exit}' "${_vm_dir}/vm.conf" 2> "/dev/null" || true)"
		_cfg_conf_iso="$(awk -F= '/^install_iso=/{sub(/^install_iso=/,""); gsub(/^"|"$/,""); print; exit}' "${_vm_dir}/vm.conf" 2> "/dev/null" || true)"
	fi
	[ -f "${_vm_dir}/vm.env" ] && . "${_vm_dir}/vm.env"
	_cfg_guest="${VM_GUEST:-${1:-lx}}"
	_cfg_port="${VM_SSH_PORT:-${_cfg_conf_ssh:-$(_default_port "${_cfg_guest}")}}"
	_cfg_ser_port="${VM_SERIAL_PORT:-${_cfg_conf_ser:-$((_cfg_port + 2000))}}"
	_cfg_install_iso="${VM_INSTALL_ISO:-${_cfg_conf_iso:-}}"
	_cfg_ram="${VM_RAM:-2G}"; _cfg_cpus="${VM_CPUS:-2}"; _cfg_gui="${VM_GUI:-0}"
}

_is_running() {
	[ -f "${_vm_dir}/qemu.pid" ] || return 1
	_pid="$(cat "${_vm_dir}/qemu.pid" 2> "/dev/null" || true)"
	_is_pid_running "${_pid}"
}

_launch_qemu() {
	_read_cfg "${1:-lx}"
	_qbin="$(_qemu_bin)"
	[ -x "${_qbin}" ] || command -v "${_qbin}" > "/dev/null" 2>&1 || { _ui_err "${_qbin} não encontrado."; return 1; }
	_accel="$(_qemu_accel)" || return 1
	_LAST_ACCEL="${_accel}"
	_net_extra="${2:-}"
	if _launch_qemu_with_accel "${_accel}" "${_net_extra}"; then
		return 0
	fi
	if _is_win_host && [ "${_accel}" = "whpx" ]; then
		if [ "${VM_ALLOW_TCG:-}" = "0" ]; then
			[ -s "${_vm_dir}/qemu.log" ] && tail -n 20 "${_vm_dir}/qemu.log" >&2 || true
			_ui_err "WHPX falhou e TCG foi desabilitado (VM_ALLOW_TCG=0). Ative WHPX com: DISM /online /Enable-Feature /FeatureName:HypervisorPlatform /All /NoRestart."
			return 1
		fi
		_ui_warn "WHPX indisponível ou em conflito; aplicando fallback para '-accel tcg'. Ative WHPX com: DISM /online /Enable-Feature /FeatureName:HypervisorPlatform /All /NoRestart." >&2
		_LAST_ACCEL="tcg"
		if _launch_qemu_with_accel "tcg" "${_net_extra}"; then
			return 0
		fi
	fi
	[ -s "${_vm_dir}/qemu.log" ] && { _ui_warn "--- qemu.log (tail) ---"; tail -n 20 "${_vm_dir}/qemu.log" >&2 || true; }
	_ui_err "Falha ao iniciar QEMU '${_vm_name}' com accel=${_accel}."
	return 1
}

case "${_action}" in
	create)
		_guest_id="$1"; _img_path="$2"; _vm_user="$3"; _vm_ip="$4"; _ram="$5"; _cpus="$6"; _disk="$7"
		[ -d "${_vm_dir}" ] && { _ui_err "VM '${_vm_name}' já existe em ${_vm_dir}."; exit 1; }
		mkdir -p "${_vm_dir}"
		_port="$(_alloc_free_port 2222 2299)" || { _ui_err "Nenhuma porta SSH livre em 2222..2299."; exit 1; }
		_ser_port="$(_alloc_free_port 4222 4299)" || { _ui_err "Nenhuma porta serial livre em 4222..4299."; exit 1; }
		_is_iso=0
		case "${_img_path}" in *.iso|*.ISO) _is_iso=1 ;; esac
		cat <<- EOF >| "${_vm_dir}/vm.env"
			VM_GUEST="${_guest_id}"
			VM_USER="${_vm_user}"
			VM_SSH_PORT="${_port}"
			VM_SERIAL_PORT="${_ser_port}"
			VM_RAM="${_ram}"
			VM_CPUS="${_cpus}"
			VM_GUI="${VM_GUI:-0}"
		EOF
		cat <<- EOF >| "${_vm_dir}/vm.conf"
			guest=${_guest_id}
			user=${_vm_user}
			ssh_port=${_port}
			serial_port=${_ser_port}
			ram=${_ram}
			cpus=${_cpus}
			gui=${VM_GUI:-0}
		EOF
		if [ "${_is_iso}" -eq 1 ]; then
			printf 'VM_INSTALL_ISO="%s"\n' "${_img_path}" >> "${_vm_dir}/vm.env"
			printf 'install_iso=%s\n' "${_img_path}" >> "${_vm_dir}/vm.conf"
		fi
		_vm_clean_known_hosts "127.0.0.1" "${_port}"
		_qimg="$(_qemu_img_bin)"
		if [ "${_guest_id}" = "lx" ] || [ "${_guest_id}" = "fb" ] || [ "${_guest_id}" = "ix" ]; then
			if [ "${_is_iso}" -eq 1 ]; then
				"${_qimg}" create -f qcow2 "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			else
				cp "${_img_path}" "${_vm_dir}/disk0.qcow2"; "${_qimg}" resize "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			fi
			_vm_build_cidata_iso "${_guest_id}" "${_vm_name}" "${_vm_user}" "" "" "${_vm_dir}/cidata.iso"
			_launch_qemu "${_guest_id}"
			_ssh_max=90
			[ "${_LAST_ACCEL:-}" = "tcg" ] && _ssh_max=180
			if ! _wait_qemu_ssh "${_vm_user}" "${_port}" "${_ssh_max}"; then
				[ -s "${_vm_dir}/serial.log" ] && { _ui_warn "--- serial.log (tail -n 30) ---"; tr -d '\r' < "${_vm_dir}/serial.log" | tail -n 30 >&2 || true; }
				_ui_warn "SSH de '${_vm_name}' (127.0.0.1:${_port}) não respondeu no tempo limite ($((_ssh_max * 2))s)."
			fi
			rm -f "${_vm_dir}/cidata.iso" 2> "/dev/null" || true
		elif [ "${_guest_id}" = "nb" ]; then
			"${_qimg}" convert -f raw -O qcow2 "${_img_path}" "${_vm_dir}/disk0.qcow2"; "${_qimg}" resize "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_launch_qemu "${_guest_id}"
			_nb_prov="${_setup_root}/common/vm/netbsd-provision.py"
			_pubkey="$(_vm_find_ssh_pubkey)"
			_py_nb="$(command -v python3 2> "/dev/null" || command -v python 2> "/dev/null" || echo "python3")"
			if _is_win_host; then
				_nb_dev="tcp:127.0.0.1:${_ser_port}"
			else
				_nb_dev="unix:${_vm_dir}/console.sock"
			fi
			if [ -f "${_nb_prov}" ] && [ -n "${_pubkey}" ]; then
				_ui_sub "Provisionando NetBSD via console serial QEMU (${_nb_dev})..."
				if "${_py_nb}" -B "${_nb_prov}" "${_nb_dev}" "${_vm_name}" "${_vm_user}" "${_pubkey}" "dhcp" "" 480; then
					_ssh_max=90
					[ "${_LAST_ACCEL:-}" = "tcg" ] && _ssh_max=180
					if ! _wait_qemu_ssh "${_vm_user}" "${_port}" "${_ssh_max}"; then
						[ -s "${_vm_dir}/serial.log" ] && { _ui_warn "--- serial.log (tail -n 30) ---"; tr -d '\r' < "${_vm_dir}/serial.log" | tail -n 30 >&2 || true; }
						_ui_warn "SSH de '${_vm_name}' (127.0.0.1:${_port}) não respondeu no tempo limite ($((_ssh_max * 2))s)."
					fi
				else
					_ui_warn "Provisionamento serial do NetBSD não concluiu automaticamente; use 'console' se necessário."
				fi
			fi
		elif [ "${_guest_id}" = "wn" ]; then
			_qemu_create_wn
		else
			"${_qimg}" create -f qcow2 "${_vm_dir}/disk0.qcow2" "${_disk}" > "/dev/null"
			_pubkey="$(_vm_find_ssh_pubkey)"
			_pxe_dir="$(_vm_mktemp_dir)" || exit 1
			[ -n "${_pxe_dir}" ] && [ "${_pxe_dir}" != "/" ] && [ -d "${_pxe_dir}" ] || { _ui_err "Diretório temporário PXE inválido: '${_pxe_dir}'."; exit 1; }
			_OB_PXE_DIR="${_pxe_dir}"
			_ob_install_ok=0
			trap '[ "${_ob_install_ok:-0}" = "0" ] && [ -s "${_OB_PXE_DIR}/http.log" ] && tail -n 16 "${_OB_PXE_DIR}/http.log" >&2 || true; _ob_pxe_server_stop' EXIT INT TERM
			_ob_prepare_pxe_dir "${_pxe_dir}" "${_img_path}" "${_vm_name}" "${_vm_user}" "${_pubkey}" "" "" "dhcp"
			_py_http="$(command -v python3 2> "/dev/null" || command -v python 2> "/dev/null" || echo "python3")"
			"${_py_http}" -B -c '
import functools, http.server, os, sys

pid_file, port_file, serve_dir = sys.argv[1], sys.argv[2], sys.argv[3]

def atomic_write(path, value):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(str(value) + "\n")
        f.flush()
    os.replace(tmp, path)

handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=serve_dir)
httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
port = httpd.server_address[1]
atomic_write(pid_file, os.getpid())
atomic_write(port_file, port)
sys.stderr.write(f"serving {serve_dir} on 127.0.0.1:{port}\n")
sys.stderr.flush()
httpd.serve_forever()
' "$(_win_path "${_pxe_dir}/http.pid")" "$(_win_path "${_pxe_dir}/http.port")" "$(_win_path "${_pxe_dir}/http")" > "${_pxe_dir}/http.log" 2>&1 &
			_OB_HTTP_PID=$!
			_ob_http_port=""
			_ob_poll=0
			while [ "${_ob_poll}" -lt 50 ]; do
				if [ -s "${_pxe_dir}/http.port" ]; then
					_ob_cand="$(tr -d ' \t\r\n' < "${_pxe_dir}/http.port" 2> "/dev/null" || true)"
					case "${_ob_cand}" in
						''|*[!0-9]*) ;;
						*) [ "${_ob_cand}" -gt 1024 ] && { _ob_http_port="${_ob_cand}"; break; } ;;
					esac
				fi
				sleep 0.1
				_ob_poll=$((_ob_poll + 1))
			done
			_ob_hpid="$(cat "${_pxe_dir}/http.pid" 2> "/dev/null" || true)"
			if [ -z "${_ob_http_port}" ] || ! _is_pid_running "${_ob_hpid}"; then
				[ -s "${_pxe_dir}/http.log" ] && tail -n 16 "${_pxe_dir}/http.log" >&2 || true
				_ui_err "Servidor HTTP efêmero do OpenBSD falhou ao iniciar."
				exit 1
			fi
			if ! "${_py_http}" -B -c 'import sys,urllib.request; r=urllib.request.urlopen(sys.argv[1],timeout=3); sys.exit(0 if r.status==200 else 1)' "http://127.0.0.1:${_ob_http_port}/install.conf" > "/dev/null" 2>&1; then
				[ -s "${_pxe_dir}/http.log" ] && tail -n 16 "${_pxe_dir}/http.log" >&2 || true
				_ui_err "Falha ao validar HTTP 200 em http://127.0.0.1:${_ob_http_port}/install.conf."
				exit 1
			fi
			_launch_qemu "${_guest_id}" ",tftp=$(_win_path "${_pxe_dir}/tftp"),bootfile=auto_install,guestfwd=tcp:10.0.2.2:80-tcp:127.0.0.1:${_ob_http_port}"
			_ui_sub "OpenBSD autoinstall(8) em andamento via QEMU TFTP + HTTP (127.0.0.1:${_ob_http_port}, zero PTY)..."
			if ! _wait_qemu_ssh "root" "${_port}" 256; then
				[ -s "${_vm_dir}/serial.log" ] && { _ui_warn "--- serial.log (tail -n 30) ---"; tr -d '\r' < "${_vm_dir}/serial.log" | tail -n 30 >&2 || true; }
				_ui_err "OpenBSD autoinstall(8) não concluiu via SSH em 127.0.0.1:${_port}."
				exit 1
			fi
			_ob_install_ok=1; _ob_pxe_server_stop; trap - EXIT INT TERM
			_vm_postboot_openbsd "${_vm_user}" "127.0.0.1" "${_port}" || true
		fi
		_ui_ok "VM '${_vm_name}' provisionada via QEMU (127.0.0.1:${_port})!" ;;
	start)   _is_running || _launch_qemu "${1:-lx}" ;;
	ensure)
		_read_cfg "${1:-lx}"
		_is_running || _launch_qemu "${_cfg_guest}"
		_w=0
		while [ "${_w}" -lt 32 ]; do
			_tcp_port_open "${_cfg_port}" && exit 0
			if ! _is_running; then
				[ -s "${_vm_dir}/qemu.log" ] && tail -n 20 "${_vm_dir}/qemu.log" >&2 || true
				_ui_err "QEMU '${_vm_name}' parou durante ensure."
				exit 1
			fi
			sleep 1; _w=$((_w + 1))
		done
		_ui_err "QEMU '${_vm_name}' não abriu SSH em 127.0.0.1:${_cfg_port} após 32s."; exit 1
		;;
	stop)
		if _is_running; then
			_pid="$(cat "${_vm_dir}/qemu.pid" 2> "/dev/null" || true)"
			_kill_pid "${_pid}"
		fi
		rm -f "${_vm_dir}/qemu.pid"
		;;
	restart) "$0" stop "${_vm_name}"; sleep 1; "$0" start "${_vm_name}" "${1:-lx}" ;;
	status)  if _is_running; then _ui_ok "${_vm_name}: running (PID $(cat "${_vm_dir}/qemu.pid"))"; else _ui_info "${_vm_name}: stopped"; fi ;;
	console)
		if [ -f "${_vm_dir}/serial.port" ]; then
			_sp="$(cat "${_vm_dir}/serial.port" 2> "/dev/null" || true)"
			[ -n "${_sp}" ] || { _ui_err "Porta serial ausente para '${_vm_name}'."; exit 1; }
			socat -,raw,echo=0 "TCP:127.0.0.1:${_sp}"
		else
			[ -S "${_vm_dir}/console.sock" ] || { _ui_err "Socket serial ausente para '${_vm_name}'."; exit 1; }
			socat -,raw,echo=0 "UNIX-CONNECT:${_vm_dir}/console.sock"
		fi
		;;
	port)    _read_cfg "${1:-lx}"; echo "${_cfg_port}" ;;
	ip)      echo "127.0.0.1" ;;
	snapshot)
		_snap="${1:-snap-$(date +%Y%m%d-%H%M%S)}"
		"$(_qemu_img_bin)" snapshot -c "${_snap}" "${_vm_dir}/disk0.qcow2"
		_ui_ok "Snapshot QEMU criado: ${_snap}"
		;;
	destroy)
		_force=0
		[ "${1:-}" = "--force" ] || [ "${1:-}" = "-f" ] && _force=1
		if [ "${_force}" -eq 0 ] && ! _ui_confirm "Remover VM QEMU '${_vm_name}' em ${_vm_dir}?"; then
			_ui_info "Cancelado."; exit 0
		fi
		_read_cfg "lx"
		"$0" stop "${_vm_name}"
		rm -rf "${_vm_dir}"
		rmdir "${_vms_root}" 2> "/dev/null" || true
		_vm_clean_known_hosts "127.0.0.1" "${_cfg_port}"
		_vm_state_delete "${_vm_name}"
		_ui_ok "VM '${_vm_name}' removida sem vestígios!"
		;;
	*) _ui_err "Ação desconhecida: ${_action}"; exit 1 ;;
esac
