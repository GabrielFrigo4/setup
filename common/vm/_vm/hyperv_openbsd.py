# ----------------------------------------------------------------
# Module: Hyper-V Gen 1 OpenBSD autoinstall(8) COM1/HTTP Bridge
# ----------------------------------------------------------------
"""Drive official OpenBSD autoinstall(8) on Hyper-V Gen 1 via COM1 + local HTTP."""

from __future__ import annotations

import ctypes
import functools
import http.server
import importlib.util
import subprocess
import tempfile
import threading
import time
from pathlib import Path

from . import cidata, defaults, hyperv_console, ui

_PIPE_DROP_ERRS = (109, 232, 233)


def render_openbsd_install_conf(vm_name: str, vm_user: str, pubkey: str) -> str:
    """Render an official OpenBSD autoinstall(8) response file for Hyper-V Gen 1."""
    tz = cidata._host_timezone()
    return "\n".join(
        [
            "Change the default console to com0 = yes",
            "Which speed should com0 use = 115200",
            f"System hostname = {vm_name}",
            "Which network interface do you wish to configure = hvn0",
            "IPv4 address for hvn0 = autoconf",
            "IPv6 address for hvn0 = none",
            "Which network interface do you wish to configure = done",
            "Password for root account = *************",
            f"Public ssh key for root account = {pubkey}",
            "Start sshd(8) by default = yes",
            "Do you expect to run the X Window System = no",
            f"Setup a user = {vm_user}",
            f"Full name for user {vm_user} = {vm_user}",
            f"Password for user {vm_user} = *************",
            f"Public ssh key for user {vm_user} = {pubkey}",
            "Allow root ssh login = prohibit-password",
            f"What timezone are you in = {tz or 'UTC'}",
            "Which disk is the root disk = wd0",
            "Encrypt the root disk with a = no",
            "Use (W)hole disk MBR, whole disk (G)PT = gpt",
            "Use (A)uto layout = a",
            "Which disk do you wish to initialize = done",
            "Location of sets = http",
            "HTTP proxy URL = none",
            "HTTP Server = cdn.openbsd.org",
            "Set name(s) = -x* -game*",
            "Set name(s) = done",
            "Directory does not contain SHA256.sig. Continue without verification = no",
            "",
        ]
    )


class _QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format: str, *args: object) -> None:
        return


def serve_install_conf(
    content: str, bind_ip: str = "127.0.0.1"
) -> tuple[http.server.ThreadingHTTPServer, int, tempfile.TemporaryDirectory[str]]:
    """Serve install.conf on an ephemeral HTTP port bound to bind_ip."""
    tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
    (Path(tmp.name) / "install.conf").write_text(content, encoding="utf-8", newline="\n")
    handler = functools.partial(_QuietHandler, directory=tmp.name)
    httpd = http.server.ThreadingHTTPServer((bind_ip, 0), handler)
    port = httpd.server_address[1]
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    return httpd, port, tmp


def _write_slow(con: object, data: bytes, delay: float = 0.05) -> None:
    """Send bytes one at a time so polling bootloaders (CDBOOT) do not drop characters."""
    for ch in data:
        if getattr(con, "win_pipe", False):
            nw = ctypes.c_uint32(0)
            buf = ctypes.create_string_buffer(bytes([ch]), 1)
            ok = False
            while not ok:
                if con._k32.WriteFile(con.fd, buf, 1, ctypes.byref(nw), None):  # type: ignore[attr-defined]
                    ok = True
                    break
                err = ctypes.get_last_error()
                if err in _PIPE_DROP_ERRS and time.monotonic() < con.deadline:  # type: ignore[attr-defined]
                    con._win_reconnect()  # type: ignore[attr-defined]
                    continue
                raise TimeoutError(f"Falha escrevendo byte no pipe COM1 (err={err}).")
        else:
            con.write_frame(bytes([ch]))  # type: ignore[attr-defined]
        time.sleep(delay)


def run_openbsd_hyperv_autoinstall(
    vm_name: str, vm_user: str, pubkey: str, timeout_sec: int = 480
) -> bool:
    """Drive official OpenBSD autoinstall(8) on Hyper-V Gen 1 via COM1 + local HTTP."""
    host_ip = hyperv_console.default_switch_host_ip()
    if not host_ip:
        ui.err("Não foi possível obter IP do host em 'vEthernet (Default Switch)'.")
        return False
    conf = render_openbsd_install_conf(vm_name, vm_user, pubkey)
    httpd, port, tmp = serve_install_conf(conf, host_ip)
    url = f"http://{host_ip}:{port}/install.conf"
    ui.step(f"OpenBSD autoinstall(8) ativo em {url}; redirecionando boot para COM1...")
    try:
        prov_path = defaults.vm_dir() / "netbsd-provision.py"
        spec = importlib.util.spec_from_file_location("_nb_serial", prov_path)
        if spec is None or spec.loader is None:
            return False
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        deadline = time.monotonic() + timeout_sec
        pipe_path = f"\\\\.\\pipe\\{vm_name}-com1"
        with mod.SerialConsole(pipe_path, deadline) as con:
            time.sleep(1.5)
            hyperv_console.send_vm_keys(vm_name, ["stty com0 115200", "set tty com0"], delay_ms=400)
            con.expect([b"boot>"], poke_interval=5.0, poke_bytes=b"")
            _write_slow(con, b"boot\r")
            host_prompt = f"{vm_name}#".encode("ascii")
            pat = con.expect(
                [b"(A)utoinstall", b"Autoinstall", b"Response file location", host_prompt, b"# "],
                poke_interval=20.0,
                poke_bytes=b"",
            )
            if pat in (host_prompt, b"# "):
                ui.err("OpenBSD autoinstall(8) caiu para shell inesperadamente.")
                return False
            if pat in (b"(A)utoinstall", b"Autoinstall"):
                _write_slow(con, b"a\r")
                con.expect(
                    [b"Response file location", b"Location of response file", b"Network interface"],
                    poke_interval=10.0,
                    poke_bytes=b"",
                )
            _write_slow(con, url.encode("ascii") + b"\r", delay=0.02)
            con.expect([b"CONGRATULATIONS", b"login:"], poke_interval=30.0, poke_bytes=b"")
        safe_vm = vm_name.replace("'", "''")
        subprocess.run(
            [hyperv_console._ps_exe(), "-NoProfile", "-NonInteractive", "-Command", f"Set-VMDvdDrive -VMName '{safe_vm}' -Path $null -ErrorAction SilentlyContinue"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False,
        )
        return True
    except TimeoutError as exc:
        ui.err(f"OpenBSD autoinstall(8) via COM1 expirou: {exc}")
        return False
    finally:
        httpd.shutdown()
        httpd.server_close()
        tmp.cleanup()
