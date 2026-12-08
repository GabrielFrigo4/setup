#!/usr/bin/env python3
# ----------------------------------------------------------------
# Utility: Unattended Serial Console Provisioner for BSD Guests
# ----------------------------------------------------------------

import argparse
import os
import pty
import re
import select
import subprocess
import sys
import time


def match_openbsd(tail, st, user, pubkey, ip_addr, gw_addr):
    if re.search(r"boot>\s*$", tail):
        if not st["tty_set"]:
            st["tty_set"] = True
            return "set tty com0\n"
        return "boot\n"
    if re.search(r"\(I\)nstall,\s*\(U\)pgrade", tail, re.I):
        return "I\n"
    if re.search(r"Terminal type\??\s*(\[[^\]]+\]\s*)?$", tail, re.I):
        return "vt220\n"
    if re.search(r"Choose your keyboard layout", tail, re.I):
        return "us\n"
    if re.search(r"System hostname", tail, re.I):
        return f"{user}-openbsd\n"
    if re.search(r"(Network interface to configure|Which network interface)", tail, re.I):
        if st["iface_idx"] == 0:
            st["iface_idx"] = 1
            return "\n"
        return "done\n"
    if re.search(r"IPv4 address for", tail, re.I):
        return f"{ip_addr}\n" if ip_addr else "autoconf\n"
    if re.search(r"Netmask for", tail, re.I):
        return "255.255.255.0\n"
    if re.search(r"IPv6 address for", tail, re.I):
        return "none\n"
    if re.search(r"Default IPv4 route", tail, re.I):
        return f"{gw_addr}\n"
    if re.search(r"DNS domain name", tail, re.I):
        return "localdomain\n"
    if re.search(r"DNS nameservers", tail, re.I):
        return "1.1.1.1\n"
    if re.search(r"Password for root account", tail, re.I):
        return "OpenBSDTemp!1\n"
    if re.search(r"Start sshd\(8\) by default", tail, re.I):
        return "yes\n"
    if re.search(r"Do you expect to run the X Window System", tail, re.I):
        return "no\n"
    if re.search(r"Change the default console to com0", tail, re.I):
        return "yes\n"
    if re.search(r"Which speed should com0 use", tail, re.I):
        return "115200\n"
    if re.search(r"Setup a user", tail, re.I):
        return f"{user}\n"
    if re.search(r"Full name for user", tail, re.I):
        return "\n"
    if re.search(r"Password for user", tail, re.I):
        return "OpenBSDTemp!1\n"
    if re.search(r"Public ssh key for (user|root)", tail, re.I):
        return f"{pubkey}\n"
    if re.search(r"Allow root ssh login", tail, re.I):
        return "prohibit-password\n"
    if re.search(r"disable sshd\(8\) logins to root", tail, re.I):
        return "no\n"
    if re.search(r"What (sub-)?timezone", tail, re.I):
        return "UTC\n"
    if re.search(r"Which disk is the root disk", tail, re.I):
        return "sd0\n"
    if re.search(r"Encrypt the root disk", tail, re.I):
        return "no\n"
    if re.search(r"whole disk \(G\)PT", tail, re.I):
        return "G\n"
    if re.search(r"Use \(W\)hole disk", tail, re.I):
        return "W\n"
    if re.search(r"Use \(A\)uto layout", tail, re.I):
        return "A\n"
    if re.search(r"Which disk do you wish to initialize", tail, re.I):
        return "done\n"
    if re.search(r"Location of sets", tail, re.I):
        if not st["sets_done"]:
            st["sets_done"] = True
            return "http\n"
        return "done\n"
    if re.search(r"HTTP proxy URL", tail, re.I):
        return "none\n"
    if re.search(r"HTTP Server\?", tail, re.I):
        return "cdn.openbsd.org\n"
    if re.search(r"Server directory\?", tail, re.I):
        return "\n"
    if re.search(r"Set name\(s\)\?", tail, re.I):
        if not st["sets_picked"]:
            st["sets_picked"] = True
            return "-x* -game*\n"
        return "done\n"
    if re.search(r"Are you \*SURE\* your .* is complete without", tail, re.I):
        return "yes\n"
    if re.search(r"SHA256\.sig|Continue without verification|Continue anyway\?", tail, re.I):
        return "yes\n"
    if re.search(r"Time appears wrong", tail, re.I):
        return "yes\n"
    if re.search(r"Exit to \(S\)hell, \(H\)alt or \(R\)eboot", tail, re.I):
        st["in_shell"] = True
        return "S\n"
    if st["in_shell"] and not st["halted"] and re.search(r"(?m)^[^\n]*#\s*$", tail):
        st["halted"] = True
        site_cmds = (
            f"id {user} >/dev/null 2>&1 || useradd -m -G wheel -s /bin/ksh {user}; "
            f"mkdir -p /home/{user}/.ssh && chmod 0700 /home/{user}/.ssh; "
            f"printf '%s\\n' '{pubkey}' > /home/{user}/.ssh/authorized_keys; "
            f"chown -R {user}:{user} /home/{user}/.ssh && chmod 0600 /home/{user}/.ssh/authorized_keys; "
            f"printf 'permit nopass {user} as root\\n' > /etc/doas.conf; "
            "chmod 0400 /etc/doas.conf; "
            "printf 'set tty com0\\n' > /etc/boot.conf; "
            "printf 'PermitRootLogin prohibit-password\\nPasswordAuthentication no\\nAcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config"
        )
        return f'chroot /mnt sh -c "{site_cmds}" && halt -p\n'
    return None


def match_netbsd(tail, st, user, pubkey, ip_addr, gw_addr):
    if not st["logged_in"] and re.search(r"Drop to boot prompt", tail, re.I):
        st["nb_phase"] = "prompt"
        return "3"
    if not st["logged_in"] and st["nb_phase"] == "prompt" and re.search(r"(?m)^>\s*$", tail):
        st["nb_phase"] = "tty"
        return "consdev com0\n"
    if not st["logged_in"] and st["nb_phase"] == "tty" and re.search(r"(?m)^>\s*$", tail):
        st["nb_phase"] = "booting"
        return "boot\n"
    if not st["logged_in"] and re.search(r"login:\s*$", tail, re.I):
        st["logged_in"] = True
        return "root\n"
    if st["logged_in"] and not st["halted"] and re.search(r"(?m)^[^\n]*#\s*$", tail):
        st["halted"] = True
        net_cfg = ""
        if ip_addr and gw_addr:
            net_cfg = (
                f"echo 'ifconfig_vioif0=\"inet {ip_addr} netmask 255.255.255.0\"' >> /etc/rc.conf; "
                f"echo 'defaultroute=\"{gw_addr}\"' >> /etc/rc.conf; "
                "echo 'dhcpcd=NO' >> /etc/rc.conf; "
                "printf 'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n' > /etc/resolv.conf; "
            )
        else:
            net_cfg = "echo 'dhcpcd=YES' >> /etc/rc.conf; "
        return (
            f"{net_cfg}"
            "echo 'sshd=YES' >> /etc/rc.conf; "
            "mkdir -p /root/.ssh && chmod 0700 /root/.ssh; "
            f"printf '%s\\n' '{pubkey}' > /root/.ssh/authorized_keys && chmod 0600 /root/.ssh/authorized_keys; "
            f"id {user} >/dev/null 2>&1 || useradd -m -G wheel -s /bin/sh {user}; "
            f"mkdir -p /home/{user}/.ssh && chmod 0700 /home/{user}/.ssh; "
            f"printf '%s\\n' '{pubkey}' > /home/{user}/.ssh/authorized_keys; "
            f"chown -R {user} /home/{user}/.ssh && chmod 0600 /home/{user}/.ssh/authorized_keys; "
            "printf 'PermitRootLogin prohibit-password\\nAcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config; "
            "shutdown -p now\n"
        )
    return None


def match_illumos(tail, st, user, pubkey, ip_addr, gw_addr):
    if not st["logged_in"] and ("Welcome to OmniOS" in tail or "Boot Single User" in tail):
        st["logged_in"] = True
        return "2"
    if "Enter user name for system maintenance" in tail:
        return "root\r\n"
    if "Enter root password" in tail:
        return "\r\n"
    if not st["in_shell"] and ("# " in tail[-80:] or "root@" in tail[-80:]):
        st["in_shell"] = True
        st["halted"] = True
        return (
            "rm -f /.initialboot; "
            "/sbin/zfs destroy -r rpool/export >/dev/null 2>&1 || true; "
            "/sbin/zfs create -o mountpoint=/home rpool/home >/dev/null 2>&1 || true; "
            "/bin/chmod 0555 /home; /usr/sbin/useradd -D -b /home; /bin/cp /etc/nsswitch.dns /etc/nsswitch.conf; "
            "zpool reguid rpool >/dev/null 2>&1 || true; "
            "ipadm show-if vioif0 >/dev/null 2>&1 || ipadm create-if vioif0; "
            "ipadm delete-addr vioif0/v4 >/dev/null 2>&1 || true; "
            f"ipadm create-addr -T static -a {ip_addr}/24 vioif0/v4; "
            f"route -p add default {gw_addr} >/dev/null 2>&1 || true; "
            "printf 'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n' > /etc/resolv.conf; "
            "svcadm disable svc:/system/cloud-init:initlocal svc:/system/cloud-init:init svc:/system/cloud-init:modules svc:/system/cloud-init:final >/dev/null 2>&1 || true; "
            f"id {user} >/dev/null 2>&1 || useradd -m -d /home/{user} -s /bin/bash -P 'Primary Administrator' {user}; "
            f"passwd -N {user} >/dev/null 2>&1 || true; "
            f"mkdir -p /home/{user}/.ssh && chmod 0700 /home/{user}/.ssh; "
            f"printf '%s\\n' '{pubkey}' > /home/{user}/.ssh/authorized_keys && chown -R {user} /home/{user}/.ssh && chmod 0600 /home/{user}/.ssh/authorized_keys; "
            f"mkdir -p /root/.ssh && chmod 0700 /root/.ssh && printf '%s\\n' '{pubkey}' > /root/.ssh/authorized_keys && chmod 0600 /root/.ssh/authorized_keys; "
            f"mkdir -p /etc/sudoers.d && printf '%s ALL=(ALL) NOPASSWD: ALL\\n' '{user}' > /etc/sudoers.d/{user} && chmod 0440 /etc/sudoers.d/{user}; "
            "grep -q '^AcceptEnv HOST_OS' /etc/ssh/sshd_config || printf 'AcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config; "
            "svcadm enable -r ssh >/dev/null 2>&1 || true; poweroff\r\n"
        )
    return None


def run_serial_session(cmd, guest, user, pubkey, ip_addr, gw_addr, timeout_total=480):
    master_fd, slave_fd = pty.openpty()
    proc = subprocess.Popen(cmd, stdin=slave_fd, stdout=slave_fd, stderr=slave_fd, close_fds=True)
    os.close(slave_fd)
    st = {"tty_set": False, "iface_idx": 0, "sets_done": False, "sets_picked": False, "in_shell": False, "nb_phase": "", "logged_in": False, "halted": False}
    buf, last_rx, deadline = "", 0.0, time.time() + timeout_total
    try:
        while time.time() < deadline:
            rlist, _, _ = select.select([master_fd], [], [], 0.4)
            if master_fd in rlist:
                try:
                    data = os.read(master_fd, 4096)
                except OSError:
                    break
                if not data:
                    break
                text = data.decode("utf-8", errors="ignore")
                sys.stdout.write(text)
                sys.stdout.flush()
                buf = (buf + text)[-4096:]
                last_rx = time.time()
                if st["halted"] and re.search(r"The operating system has halted|powering down|System halted|acpi0: entering state S5|The system is down|syncing file systems\.\.\. done", buf, re.I):
                    time.sleep(2)
                    break
            elif buf and (time.time() - last_rx) >= 0.35:
                tail = buf[-512:]
                if guest == "ob":
                    resp = match_openbsd(tail, st, user, pubkey, ip_addr, gw_addr)
                elif guest == "il":
                    resp = match_illumos(tail, st, user, pubkey, ip_addr, gw_addr)
                else:
                    resp = match_netbsd(tail, st, user, pubkey, ip_addr, gw_addr)
                if resp is not None:
                    os.write(master_fd, resp.encode("utf-8"))
                    buf = ""
                    last_rx = time.time()
            if proc.poll() is not None:
                break
        if proc.poll() is None:
            proc.terminate()
    finally:
        try:
            os.close(master_fd)
        except OSError:
            pass
    return 0 if st["halted"] else 1


def main():
    parser = argparse.ArgumentParser(description="Unattended BSD serial provisioner")
    parser.add_argument("--guest", required=True, choices=["ob", "nb", "il"])
    parser.add_argument("--user", required=True)
    parser.add_argument("--pubkey", required=True)
    parser.add_argument("--ip", default="")
    parser.add_argument("--gw", default="")
    parser.add_argument("--timeout", type=int, default=480)
    parser.add_argument("cmd", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    cmd = [c for c in args.cmd if c != "--"]
    if not cmd:
        sys.exit(1)
    sys.exit(run_serial_session(cmd, args.guest, args.user, args.pubkey, args.ip, args.gw, timeout_total=args.timeout))


if __name__ == "__main__":
    main()
