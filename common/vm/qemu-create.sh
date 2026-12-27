#!/usr/bin/env sh
# ----------------------------------------------------------------
# Helpers: QEMU Port Allocation & Guest Creation
# ----------------------------------------------------------------
set -eu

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

_qemu_create_openbsd() {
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

class AutoInstallHandler(http.server.SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def do_GET(self):
        req_path = self.path.split("?", 1)[0]
        if req_path.endswith("install.conf"):
            self.path = "/install.conf"
        return super().do_GET()

handler = functools.partial(AutoInstallHandler, directory=serve_dir)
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
	if _is_win_host; then
		_launch_qemu "${_guest_id}" ",tftp=$(_win_path "${_pxe_dir}/tftp"),bootfile=BOOTX64.EFI"
		_ob_url="http://10.0.2.2:${_ob_http_port}/install.conf"
		_ui_sub "OpenBSD autoinstall(8) via QEMU TFTP + HTTP NAT direto (${_ob_url}, sem guestfwd)..."
		_ob_feeder="${_setup_root}/common/vm/openbsd-qemu-serial.py"
		if ! "${_py_http}" -B "${_ob_feeder}" "${_ser_port}" "${_ob_url}" "$(_win_path "${_pxe_dir}/http.log")" 150; then
			[ -s "${_pxe_dir}/http.log" ] && tail -n 16 "${_pxe_dir}/http.log" >&2 || true
			[ -s "${_vm_dir}/serial.log" ] && { _ui_warn "--- serial.log (tail -n 30) ---"; tr -d '\r' < "${_vm_dir}/serial.log" | tail -n 30 >&2 || true; }
			_ui_err "OpenBSD autoinstall(8) não baixou install.conf em ${_ob_url}."
			exit 1
		fi
	else
		_launch_qemu "${_guest_id}" ",tftp=$(_win_path "${_pxe_dir}/tftp"),bootfile=auto_install,guestfwd=tcp:10.0.2.2:80-tcp:127.0.0.1:${_ob_http_port}"
		_ui_sub "OpenBSD autoinstall(8) em andamento via QEMU TFTP + HTTP (127.0.0.1:${_ob_http_port}, zero PTY)..."
	fi
	if ! _wait_qemu_ssh "root" "${_port}" 256; then
		[ -s "${_vm_dir}/serial.log" ] && { _ui_warn "--- serial.log (tail -n 30) ---"; tr -d '\r' < "${_vm_dir}/serial.log" | tail -n 30 >&2 || true; }
		_ui_err "OpenBSD autoinstall(8) não concluiu via SSH em 127.0.0.1:${_port}."
		exit 1
	fi
	_ob_install_ok=1; _ob_pxe_server_stop; trap - EXIT INT TERM
	_vm_postboot_openbsd "${_vm_user}" "127.0.0.1" "${_port}" || true
}

_qemu_create_vm() {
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
		_qemu_create_openbsd
	fi
	_ui_ok "VM '${_vm_name}' provisionada via QEMU (127.0.0.1:${_port})!"
}
