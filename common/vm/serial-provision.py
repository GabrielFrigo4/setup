#!/usr/bin/env python3
# ----------------------------------------------------------------
# Utility: Official OpenBSD autoinstall(8) & NetBSD Fallback Driver
# ----------------------------------------------------------------

import argparse, os, pty, re, select, subprocess, sys, time, tty

ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b[=>c78]")


def build_openbsd_autoinstall(user, pubkey, ip_addr, gw_addr):
    lines = [
        f"System hostname = {user}-openbsd",
        "Which network interface do you wish to configure = vio0",
        f"IPv4 address for vio0 = {ip_addr or 'autoconf'}",
    ]
    if ip_addr:
        lines.append("Netmask for vio0 = 255.255.255.0")
    lines.extend([
        "IPv6 address for vio0 = none",
        "Which network interface do you wish to configure = done",
        f"Default IPv4 route = {gw_addr}" if gw_addr else "Default IPv4 route = none",
        "DNS domain name = localdomain",
        "DNS nameservers = 1.1.1.1",
        "Password for root account = *************",
        "Start sshd(8) by default = yes",
        "Do you expect to run the X Window System = no",
        "Change the default console to com0 = yes",
        "Which speed should com0 use = 115200",
        f"Setup a user = {user}",
        f"Full name for user {user} = {user}",
        f"Password for user {user} = *************",
        f"Public ssh key for user {user} = {pubkey}",
        f"Public ssh key for root account = {pubkey}",
        "Allow root ssh login = prohibit-password",
        "What timezone are you in = UTC",
        "Which disk is the root disk = sd0",
        "Encrypt the root disk = no",
        "Use (W)hole disk MBR, whole disk (G)PT or (E)dit = G",
        "Use (A)uto layout, (E)dit auto layout, or create (C)ustom layout = A",
        "Location of sets = http",
        "HTTP proxy URL = none",
        "HTTP Server = cdn.openbsd.org",
        "Set name(s) = -x* -game*",
        "Continue without verification = yes",
    ])
    return "\n".join(lines) + "\n"


def match_openbsd(tail, st, user, pubkey, ip_addr, gw_addr):
    if re.search(r"boot>\s*$", tail):
        if not st["tty_set"]:
            st["tty_set"] = True
            return "set tty com0\r"
        return "boot\r"
    if re.search(r"\(I\)nstall,\s*\(U\)pgrade", tail, re.I):
        if not st["conf_written"]:
            st["in_shell"] = True
            return "S\n"
        if not st["auto_started"]:
            st["auto_started"] = True
            return "A\n"
    if st["in_shell"] and not st["conf_written"] and re.search(r"(?m)^[^\n]*#\s*$", tail):
        st["conf_written"] = True
        st["in_shell"] = False
        conf = build_openbsd_autoinstall(user, pubkey, ip_addr, gw_addr)
        return f"cat <<'AUTOEOF' > /auto_install.conf\n{conf}AUTOEOF\nexit\n"
    if re.search(r"Exit to \(S\)hell, \(H\)alt or \(R\)eboot", tail, re.I):
        st["halted"] = True
        return "H\n"
    return None


def match_netbsd(tail, st, user, pubkey, ip_addr, gw_addr):
    if not st["logged_in"] and re.search(r"Drop to boot prompt", tail, re.I):
        st["nb_phase"] = "prompt"
        return "3"
    if not st["logged_in"] and st["nb_phase"] == "prompt" and re.search(r"(?m)^>\s*$", tail):
        st["nb_phase"] = "tty"
        return "consdev com0,115200\n"
    if not st["logged_in"] and st["nb_phase"] == "tty" and re.search(r"(?m)^>\s*$", tail):
        st["nb_phase"] = "booting"
        return "boot\n"
    if not st["logged_in"] and re.search(r"login:\s*$", tail, re.I):
        st["logged_in"] = True
        return "root\n"
    if st["logged_in"] and not st["halted"] and re.search(r"(?m)^[^\n]*#\s*$", tail):
        st["halted"] = True
        net_cfg = (
            f"echo 'ifconfig_vioif0=\"inet {ip_addr} netmask 255.255.255.0\"' >> /etc/rc.conf; "
            f"echo 'defaultroute=\"{gw_addr}\"' >> /etc/rc.conf; echo 'dhcpcd=NO' >> /etc/rc.conf; "
            "printf 'nameserver 1.1.1.1\\nnameserver 9.9.9.9\\n' > /etc/resolv.conf; "
            if (ip_addr and gw_addr) else "echo 'dhcpcd=YES' >> /etc/rc.conf; "
        )
        return (
            f"{net_cfg}echo 'sshd=YES' >> /etc/rc.conf; mkdir -p /root/.ssh && chmod 0700 /root/.ssh; "
            f"printf '%s\\n' '{pubkey}' > /root/.ssh/authorized_keys && chmod 0600 /root/.ssh/authorized_keys; "
            f"id {user} >/dev/null 2>&1 || useradd -m -G wheel -s /bin/sh {user}; "
            f"mkdir -p /home/{user}/.ssh && chmod 0700 /home/{user}/.ssh; "
            f"cp /root/.ssh/authorized_keys /home/{user}/.ssh/authorized_keys; "
            f"chown -R {user}:wheel /home/{user}/.ssh && chmod 0600 /home/{user}/.ssh/authorized_keys; "
            "grep -q '^consdev=' /boot.cfg 2>/dev/null || echo 'consdev=com0,115200' >> /boot.cfg; "
            "printf 'PermitRootLogin prohibit-password\\nAcceptEnv HOST_OS LC_RAW_TTY\\n' >> /etc/ssh/sshd_config; "
            "shutdown -p now\n"
        )
    return None


def run_serial_session(cmd, guest, user, pubkey, ip_addr, gw_addr, timeout_total=480):
    master_fd, slave_fd = pty.openpty()
    try:
        tty.setraw(slave_fd)
    except OSError:
        pass
    proc = subprocess.Popen(cmd, stdin=slave_fd, stdout=slave_fd, stderr=slave_fd, close_fds=True)
    os.close(slave_fd)
    st = {
        "tty_set": False, "in_shell": False, "conf_written": False, "auto_started": False,
        "nb_phase": "", "logged_in": False, "halted": False,
    }
    buf, last_rx = "", 0.0
    sys.stderr.write(f"\n[autoinstall] Aguardando boot do kernel ({guest})...\n")
    sys.stderr.flush()
    deadline = time.time() + timeout_total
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
                clean = ANSI_RE.sub("", data.decode("utf-8", errors="ignore")).replace("\r", "")
                if clean:
                    sys.stdout.write(clean)
                    sys.stdout.flush()
                buf = (buf + clean)[-4096:]
                last_rx = time.time()
                if guest == "ob" and "BdsDxe:" in clean and not st["auto_started"]:
                    st["tty_set"] = False
                if guest == "ob" and not st["tty_set"] and re.search(r"boot>\s*$", buf):
                    st["tty_set"] = True
                    time.sleep(0.15)
                    os.write(master_fd, b"set tty com0\r")
                    buf = ""
                if guest == "ob" and st["auto_started"] and re.search(r"CONGRATULATIONS!|rebooting\.\.\.|The operating system has halted", buf, re.I):
                    st["halted"] = True
                    time.sleep(2)
                    break
                if st["halted"] and re.search(r"The operating system has halted|powering down|System halted|acpi0: entering state S5", buf, re.I):
                    time.sleep(1)
                    break
            elif buf and (time.time() - last_rx) >= 0.35:
                tail = buf[-512:]
                resp = match_openbsd(tail, st, user, pubkey, ip_addr, gw_addr) if guest == "ob" else match_netbsd(tail, st, user, pubkey, ip_addr, gw_addr)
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
    if not st["halted"]:
        sys.stderr.write(f"\n[autoinstall] Encerrado sem concluir ({guest}, rc={proc.poll()}, tty_set={st['tty_set']}, auto={st['auto_started']}).\n")
    return 0 if st["halted"] else 1


def main():
    parser = argparse.ArgumentParser(description="Official OpenBSD autoinstall(8) & NetBSD fallback driver")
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
    sys.exit(run_serial_session(cmd, args.guest, args.user, args.pubkey, args.ip, args.gw, timeout_total=args.timeout))


if __name__ == "__main__":
    main()
