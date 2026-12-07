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


def run_serial_session(cmd, steps, timeout_total=420):
    master_fd, slave_fd = pty.openpty()
    proc = subprocess.Popen(
        cmd,
        stdin=slave_fd,
        stdout=slave_fd,
        stderr=slave_fd,
        close_fds=True,
    )
    os.close(slave_fd)
    buf = ""
    step_idx = 0
    deadline = time.time() + timeout_total
    try:
        while time.time() < deadline:
            rlist, _, _ = select.select([master_fd], [], [], 1.0)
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
                buf = (buf + text)[-8192:]
                while step_idx < len(steps):
                    pattern, response, delay = steps[step_idx]
                    if re.search(pattern, buf, re.IGNORECASE):
                        if delay > 0:
                            time.sleep(delay)
                        if response is not None:
                            os.write(master_fd, response.encode("utf-8"))
                        buf = ""
                        step_idx += 1
                    else:
                        break
            if proc.poll() is not None:
                break
        if proc.poll() is None:
            proc.terminate()
    finally:
        try:
            os.close(master_fd)
        except OSError:
            pass
    return proc.returncode if proc.returncode is not None else 0


def build_openbsd_steps(user, pubkey, ip_addr, gw_addr):
    site_cmds = (
        f"useradd -m -G wheel -s /bin/ksh {user}; "
        f"mkdir -p /home/{user}/.ssh && chmod 700 /home/{user}/.ssh; "
        f"printf '%s\\n' '{pubkey}' > /home/{user}/.ssh/authorized_keys; "
        f"chown -R {user}:{user} /home/{user}/.ssh && chmod 600 /home/{user}/.ssh/authorized_keys; "
        f"printf 'permit nopass {user} as root\\n' > /etc/doas.conf; "
        "chmod 0400 /etc/doas.conf; "
        "printf 'PermitRootLogin prohibit-password\\nPasswordAuthentication no\\nAcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config"
    )
    if ip_addr and gw_addr:
        net_line = f"{ip_addr}\n"
        gw_line = f"{gw_addr}\n"
        steps = [
            (r"\(I\)nstall, \(U\)pgrade", "I\n", 0.5),
            (r"Choose your keyboard layout", "us\n", 0.3),
            (r"System hostname", f"{user}-openbsd\n", 0.3),
            (r"Which network interface", "\n", 0.3),
            (r"IPv4 address for", net_line, 0.3),
            (r"Netmask for", "255.255.255.0\n", 0.3),
            (r"IPv6 address for", "none\n", 0.3),
            (r"Which network interface", "done\n", 0.3),
            (r"Default IPv4 route", gw_line, 0.3),
            (r"DNS domain name", "localdomain\n", 0.3),
            (r"DNS nameservers", "1.1.1.1\n", 0.3),
        ]
    else:
        steps = [
            (r"\(I\)nstall, \(U\)pgrade", "I\n", 0.5),
            (r"Choose your keyboard layout", "us\n", 0.3),
            (r"System hostname", f"{user}-openbsd\n", 0.3),
            (r"Which network interface", "\n", 0.3),
            (r"IPv4 address for", "autoconf\n", 0.3),
            (r"IPv6 address for", "none\n", 0.3),
            (r"Which network interface", "done\n", 0.3),
        ]
    steps.extend([
        (r"Password for root account", "OpenBSDTemp!1\n", 0.3),
        (r"Password for root account \(again\)", "OpenBSDTemp!1\n", 0.3),
        (r"Start sshd\(8\) by default", "yes\n", 0.3),
        (r"Do you expect to run the X Window System", "no\n", 0.3),
        (r"Change the default console to com0", "yes\n", 0.3),
        (r"Which speed should com0 use", "115200\n", 0.3),
        (r"Setup a user", f"{user}\n", 0.3),
        (r"Full name for user", "\n", 0.3),
        (r"Password for user", "OpenBSDTemp!1\n", 0.3),
        (r"Password for user .* \(again\)", "OpenBSDTemp!1\n", 0.3),
        (r"Public ssh key for user", f"{pubkey}\n", 0.3),
        (r"Allow root ssh login", "prohibit-password\n", 0.3),
        (r"What timezone are you in", "UTC\n", 0.3),
        (r"Which disk is the root disk", "\n", 0.3),
        (r"Use \(W\)hole disk", "W\n", 0.3),
        (r"Use \(A\)uto layout", "A\n", 0.3),
        (r"Location of sets", "http\n", 0.3),
        (r"HTTP proxy URL", "none\n", 0.3),
        (r"HTTP Server", "cdn.openbsd.org\n", 0.3),
        (r"Server directory", "\n", 0.3),
        (r"Set name\(s\)", "-x* -game*\n", 0.3),
        (r"Directory does not contain SHA256\.sig|Continue without verification", "yes\n", 0.3),
        (r"Location of sets", "done\n", 0.3),
        (r"Time appears wrong", "yes\n", 0.3),
        (r"Exit to \(S\)hell, \(H\)alt or \(R\)eboot", "S\n", 0.5),
        (r"# ", f"chroot /mnt sh -c \"{site_cmds}\" && halt -p\n", 0.5),
    ])
    return steps


def build_netbsd_steps(user, pubkey, ip_addr, gw_addr):
    net_cfg = ""
    if ip_addr and gw_addr:
        net_cfg = (
            f"echo 'ifconfig_vioif0=\"inet {ip_addr} netmask 255.255.255.0\"' >> /etc/rc.conf; "
            f"echo 'defaultroute=\"{gw_addr}\"' >> /etc/rc.conf; "
            "printf 'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n' > /etc/resolv.conf; "
        )
    else:
        net_cfg = "echo 'dhcpcd=YES' >> /etc/rc.conf; "
    setup_cmd = (
        f"{net_cfg}"
        "echo 'sshd=YES' >> /etc/rc.conf; "
        f"useradd -m -G wheel -s /bin/sh {user}; "
        f"mkdir -p /home/{user}/.ssh && chmod 700 /home/{user}/.ssh; "
        f"printf '%s\\n' '{pubkey}' > /home/{user}/.ssh/authorized_keys; "
        f"chown -R {user}:users /home/{user}/.ssh && chmod 600 /home/{user}/.ssh/authorized_keys; "
        "printf 'AcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config; "
        "service dhcpcd start || true; service network restart || true; "
        "pkg_add doas || true; "
        f"printf 'permit nopass {user} as root\\n' > /usr/pkg/etc/doas.conf || true; "
        "poweroff\n"
    )
    return [
        (r"login:", "root\n", 1.0),
        (r"# ", setup_cmd, 0.5),
    ]


def main():
    parser = argparse.ArgumentParser(description="Unattended BSD serial provisioner")
    parser.add_argument("--guest", required=True, choices=["ob", "nb"])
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
    if args.guest == "ob":
        steps = build_openbsd_steps(args.user, args.pubkey, args.ip, args.gw)
    else:
        steps = build_netbsd_steps(args.user, args.pubkey, args.ip, args.gw)
    sys.exit(run_serial_session(cmd, steps, timeout_total=args.timeout))


if __name__ == "__main__":
    main()
