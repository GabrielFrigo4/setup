# ----------------------------------------------------------------
# Module: Hyper-V Gen 1 Keyboard (WMI) & NetBSD Console Bridge
# ----------------------------------------------------------------
"""Helpers to drive Hyper-V Gen 1 boot consoles via WMI Msvm_Keyboard."""

from __future__ import annotations

import re
import shutil
import socket
import subprocess
import time

from . import ui


def _ps_exe() -> str:
    return (
        shutil.which("pwsh.exe")
        or shutil.which("pwsh")
        or shutil.which("powershell.exe")
        or shutil.which("powershell")
        or "pwsh"
    )


def _sh_sq(value: str) -> str:
    return value.replace("'", "'\\''")


def send_vm_keys(vm_name: str, lines: list[str], delay_ms: int = 400) -> bool:
    """Inject text lines (and Enter keys) into a Hyper-V VM via WMI Msvm_Keyboard."""
    safe_vm = vm_name.replace("'", "''")
    steps = []
    for item in lines:
        if item == "<ENTER>":
            steps.append("$null = Invoke-CimMethod -InputObject $kb -MethodName TypeKey -Arguments @{ keyCode = 13 }")
        else:
            esc = item.replace("'", "''")
            steps.append(f"$null = Invoke-CimMethod -InputObject $kb -MethodName TypeText -Arguments @{{ asciiText = '{esc}' }}")
            steps.append("$null = Invoke-CimMethod -InputObject $kb -MethodName TypeKey -Arguments @{ keyCode = 13 }")
        steps.append(f"Start-Sleep -Milliseconds {int(delay_ms)}")
    script = (
        "$ErrorActionPreference = 'Stop'\n"
        f"$cs = Get-CimInstance -Namespace root\\virtualization\\v2 -ClassName Msvm_ComputerSystem -Filter \"ElementName='{safe_vm}'\"\n"
        "if (-not $cs) { throw 'VM nao encontrada no WMI' }\n"
        "$kb = Get-CimAssociatedInstance -InputObject $cs -ResultClassName Msvm_Keyboard | Select-Object -First 1\n"
        "if (-not $kb) { throw 'Msvm_Keyboard indisponivel' }\n"
        + "\n".join(steps)
    )
    proc = subprocess.run(
        [_ps_exe(), "-NoProfile", "-NonInteractive", "-Command", script],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
        check=False,
    )
    if proc.returncode != 0 and proc.stderr:
        ui.warn(f"Msvm_Keyboard falhou em '{vm_name}': {proc.stderr.strip().splitlines()[-1]}")
    return proc.returncode == 0


def default_switch_host_ip() -> str:
    """Return the IPv4 address of the host vEthernet (Default Switch) adapter."""
    script = (
        "$ip = Get-NetIPAddress -InterfaceAlias '*Default Switch*' -AddressFamily IPv4 "
        "-ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty IPAddress; "
        "if ($ip) { $ip }"
    )
    proc = subprocess.run(
        [_ps_exe(), "-NoProfile", "-NonInteractive", "-Command", script],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        check=False,
    )
    for line in proc.stdout.replace("\r", "").splitlines():
        cand = line.strip()
        if re.match(r"^\d+\.\d+\.\d+\.\d+$", cand):
            return cand
    return ""


def _wait_tcp_port(ip: str, port: int = 22, timeout: float = 2.0) -> bool:
    try:
        with socket.create_connection((ip, port), timeout=timeout):
            return True
    except OSError:
        return False


def _resolve_vm_ip(vm_name: str, win_ps: str) -> str:
    proc = subprocess.run(
        [_ps_exe(), "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", win_ps, "ip", vm_name],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        check=False,
    )
    for line in proc.stdout.replace("\r", "").splitlines():
        cand = line.strip()
        if re.match(r"^\d+\.\d+\.\d+\.\d+$", cand) and not cand.startswith(("169.254.", "127.", "0.")):
            return cand
    return ""


def provision_netbsd_hyperv(
    vm_name: str, vm_user: str, pubkey: str, win_ps: str, timeout_sec: int = 180
) -> tuple[bool, str]:
    """Provision NetBSD on Hyper-V Gen 1 via WMI Msvm_Keyboard once sshd is listening."""
    deadline = time.monotonic() + timeout_sec
    vm_ip = ""
    while time.monotonic() < deadline:
        vm_ip = _resolve_vm_ip(vm_name, win_ps)
        if vm_ip and _wait_tcp_port(vm_ip, 22, 1.5):
            break
        time.sleep(2.0)
    if not vm_ip or not _wait_tcp_port(vm_ip, 22, 1.5):
        ui.err(f"NetBSD '{vm_name}' não subiu DHCP/sshd dentro do tempo limite.")
        return False, ""
    time.sleep(1.5)
    q_name, q_user, q_key = _sh_sq(vm_name), _sh_sq(vm_user), _sh_sq(pubkey)
    cmds = [
        "root",
        f"hostname '{q_name}'",
        "mkdir -p /root/.ssh && chmod 700 /root/.ssh",
        f"printf '%s\\n' '{q_key}' > /root/.ssh/authorized_keys",
        "chmod 600 /root/.ssh/authorized_keys",
        "printf 'PermitRootLogin prohibit-password\\nAcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config",
        f"id '{q_user}' >/dev/null 2>&1 || useradd -m -G wheel -s /bin/sh '{q_user}'",
        f"mkdir -p '/home/{q_user}/.ssh' && cp /root/.ssh/authorized_keys '/home/{q_user}/.ssh/authorized_keys'",
        f"chown -R '{q_user}:wheel' '/home/{q_user}/.ssh' && chmod 700 '/home/{q_user}/.ssh' && chmod 600 '/home/{q_user}/.ssh/authorized_keys'",
        f"printf 'hostname=\"%s\"\\nsshd=YES\\ndhcpcd=YES\\n' '{q_name}' >> /etc/rc.conf",
        "/etc/rc.d/sshd restart",
    ]
    if not send_vm_keys(vm_name, cmds, delay_ms=450):
        return False, vm_ip
    ssh_exe = shutil.which("ssh.exe") or shutil.which("ssh") or "ssh"
    null_file = "NUL" if ssh_exe.lower().endswith(".exe") else "/dev/null"
    for _ in range(15):
        proc = subprocess.run(
            [
                ssh_exe,
                "-n",
                "-o",
                "BatchMode=yes",
                "-o",
                "ConnectTimeout=4",
                "-o",
                "StrictHostKeyChecking=no",
                "-o",
                f"UserKnownHostsFile={null_file}",
                "-o",
                f"GlobalKnownHostsFile={null_file}",
                "-o",
                "LogLevel=ERROR",
                f"root@{vm_ip}",
                "true",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
        if proc.returncode == 0:
            return True, vm_ip
        time.sleep(1.5)
    ui.err(f"SSH sem senha não respondeu em root@{vm_ip} após provisionar NetBSD.")
    return False, vm_ip


def run_netbsd_com1_boot(vm_name: str, delay_sec: float = 0.5) -> None:
    """Wait briefly after Gen 1 power-on and redirect NetBSD boot menu to COM1."""
    time.sleep(delay_sec)
    send_vm_keys(vm_name, ["3", "consdev com0,115200", "boot"], delay_ms=400)


def run_openbsd_hyperv_autoinstall(
    vm_name: str, vm_user: str, pubkey: str, timeout_sec: int = 480
) -> bool:
    """Delegate OpenBSD Hyper-V Gen 1 autoinstall(8) to hyperv_openbsd."""
    from . import hyperv_openbsd

    return hyperv_openbsd.run_openbsd_hyperv_autoinstall(vm_name, vm_user, pubkey, timeout_sec)
