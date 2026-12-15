#!/usr/bin/env python3
# ----------------------------------------------------------------
# Provisioner: NetBSD Serial Console Provisioning (Non-Blocking)
# ----------------------------------------------------------------
import base64
import os
import select
import sys
import time
import tty


def _build_script(vm_name, vm_user, pubkey, vm_ip, gw_ip):
    if vm_ip and gw_ip and vm_ip != "dhcp":
        net_cfg = (
            f'ifconfig_${{_nic}}="inet {vm_ip} netmask 255.255.255.0"\n'
            f'defaultroute="{gw_ip}"\n'
            'dhcpcd=NO'
        )
        net_cmd = (
            "/etc/rc.d/dhcpcd onestop >/dev/null 2>&1 || pkill -x dhcpcd >/dev/null 2>&1 || true\n"
            "route -n flush -inet >/dev/null 2>&1 || true\n"
            "/etc/rc.d/network restart >/dev/null 2>&1 || true\n"
            f'ifconfig "${{_nic}}" inet {vm_ip} netmask 255.255.255.0 >/dev/null 2>&1 || true\n'
            "route -n delete default >/dev/null 2>&1 || true\n"
            f"route -n add default {gw_ip} >/dev/null 2>&1 || true"
        )
    else:
        net_cfg = "dhcpcd=YES"
        net_cmd = "/etc/rc.d/dhcpcd restart >/dev/null 2>&1 || /etc/rc.d/dhcpcd onestart >/dev/null 2>&1 || true"
    return f"""#!/bin/sh
set -e
_nic="$(ifconfig -l 2>/dev/null | tr ' ' '\\n' | grep -v '^lo' | head -n 1)"
[ -n "${{_nic}}" ] || _nic="vioif0"
if [ -f /boot.cfg ]; then
	sed -i.bak '/^consdev=/d' /boot.cfg 2>/dev/null || true
	printf 'consdev=com0,115200\\n' >> /boot.cfg
fi
cat << 'RCEOF' >> /etc/rc.conf
hostname="{vm_name}"
sshd=YES
{net_cfg}
resize_gpt=NO
resize_root=NO
RCEOF
sed -i.bak "s/\\${{_nic}}/${{_nic}}/g" /etc/rc.conf 2>/dev/null || true
printf 'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n' > /etc/resolv.conf
printf 'PermitRootLogin prohibit-password\\nAcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config
mkdir -p /root/.ssh && chmod 0700 /root/.ssh
printf '%s\\n' '{pubkey}' > /root/.ssh/authorized_keys
chmod 0600 /root/.ssh/authorized_keys
id "{vm_user}" >/dev/null 2>&1 || useradd -m -G wheel -s /bin/sh "{vm_user}"
mkdir -p "/home/{vm_user}/.ssh" && chmod 0700 "/home/{vm_user}/.ssh"
cp /root/.ssh/authorized_keys "/home/{vm_user}/.ssh/authorized_keys"
chown -R "{vm_user}:wheel" "/home/{vm_user}/.ssh" 2>/dev/null || chown -R "{vm_user}:users" "/home/{vm_user}/.ssh"
chmod 0600 "/home/{vm_user}/.ssh/authorized_keys"
{net_cmd}
/etc/rc.d/sshd restart >/dev/null 2>&1 || /etc/rc.d/sshd onestart >/dev/null 2>&1 || true
rm -f /tmp/prov.sh
printf '__NB_PROVISION_%s__\\n' 'OK'
"""


def _slow_write(fd, data):
    for i in range(0, len(data), 32):
        os.write(fd, data[i:i + 32])
        time.sleep(0.02)


def _send_provision(fd, script_b64):
    _slow_write(fd, b": > /tmp/p.b64\r")
    for i in range(0, len(script_b64), 96):
        chunk = script_b64[i:i + 96]
        _slow_write(fd, f"printf '%s' '{chunk}' >> /tmp/p.b64\r".encode("ascii"))
        time.sleep(0.05)
    _slow_write(fd, b"base64 -d /tmp/p.b64 > /tmp/prov.sh && rm -f /tmp/p.b64 && sh /tmp/prov.sh\r")


def main():
    if len(sys.argv) < 7:
        sys.stderr.write("Uso: netbsd-provision.py <nmdm> <vm> <user> <pubkey> <ip> <gw> [timeout]\n")
        return 1
    dev, vm_name, vm_user, pubkey, vm_ip, gw_ip = sys.argv[1:7]
    timeout_sec = int(sys.argv[7]) if len(sys.argv) > 7 else 240
    deadline = time.monotonic() + timeout_sec

    fd = None
    while time.monotonic() < deadline:
        if os.path.exists(dev):
            try:
                fd = os.open(dev, os.O_RDWR | os.O_NONBLOCK)
                tty.setraw(fd)
                break
            except OSError:
                pass
        time.sleep(0.5)
    if fd is None:
        sys.stderr.write(f"Timeout aguardando dispositivo serial {dev}.\n")
        return 1

    script_b64 = base64.b64encode(_build_script(vm_name, vm_user, pubkey, vm_ip, gw_ip).encode("utf-8")).decode("ascii")
    buf = b""
    state = "wait_login"
    last_rx = time.monotonic()

    try:
        while time.monotonic() < deadline:
            r, _, _ = select.select([fd], [], [], 1.0)
            if r:
                try:
                    data = os.read(fd, 4096)
                except OSError:
                    break
                if data:
                    buf = (buf + data)[-8192:]
                    last_rx = time.monotonic()
                    tail = buf[-160:]
                    if state == "wait_login":
                        if b"Choose an option" in tail:
                            os.write(fd, b"3")
                            buf = b""
                            state = "wait_boot_prompt"
                        elif b"login:" in tail:
                            os.write(fd, b"root\r")
                            buf = b""
                            state = "wait_shell"
                    elif state == "wait_boot_prompt":
                        if b"> " in tail or tail.rstrip().endswith(b">"):
                            os.write(fd, b"consdev com0,115200\r")
                            time.sleep(0.3)
                            os.write(fd, b"boot\r")
                            buf = b""
                            state = "wait_login"
                    elif state == "wait_shell":
                        if b"Terminal type?" in tail:
                            os.write(fd, b"vt100\r")
                            buf = b""
                        elif b"Password:" in tail:
                            os.write(fd, b"\r")
                            buf = b""
                        elif b"# " in tail or tail.rstrip().endswith(b"#"):
                            _send_provision(fd, script_b64)
                            state = "wait_done"
                    elif state == "wait_done" and b"__NB_PROVISION_OK__" in buf:
                        return 0
            elif state == "wait_login" and (time.monotonic() - last_rx) > 20.0:
                last_rx = time.monotonic()
                os.write(fd, b"\r")
    finally:
        os.close(fd)

    sys.stderr.write(f"Timeout aguardando provisionamento serial do NetBSD (state={state}, tail={buf[-200:]!r}).\n")
    return 1


if __name__ == "__main__":
    sys.exit(main())
