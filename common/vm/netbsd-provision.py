#!/usr/bin/env python3
# ----------------------------------------------------------------
# Provisioner: NetBSD Event-Driven Serial Console (Zero-Sleep)
# ----------------------------------------------------------------
import base64, ctypes, hashlib, os, select, socket, sys, time
try: import tty
except ImportError: tty = None
_PIPE_DROP_ERRS, _PIPE_RETRY_ERRS = (109, 232, 233), (2, 231)
def _sh_sq(val): return str(val).replace("'", "'\\''")


def _build_script(vm_name, vm_user, pubkey, vm_ip, gw_ip):
    q_name, q_user, q_key = _sh_sq(vm_name), _sh_sq(vm_user), _sh_sq(pubkey)
    if vm_ip and gw_ip and vm_ip != "dhcp":
        net_cfg = f'ifconfig_${{_nic}}="inet {vm_ip} netmask 255.255.255.0"\ndefaultroute="{gw_ip}"\ndhcpcd=NO'
        net_cmd = (
            "/etc/rc.d/dhcpcd onestop >/dev/null 2>&1 || pkill -x dhcpcd >/dev/null 2>&1 || true\n"
            "route -n flush -inet >/dev/null 2>&1 || true\n"
            "/etc/rc.d/network restart >/dev/null 2>&1 || true\n"
            f'ifconfig "${{_nic}}" inet {vm_ip} netmask 255.255.255.0 >/dev/null 2>&1 || true\n'
            f"route -n delete default >/dev/null 2>&1 || true\nroute -n add default {gw_ip} >/dev/null 2>&1 || true"
        )
    else:
        net_cfg = "dhcpcd=YES"
        net_cmd = "/etc/rc.d/dhcpcd restart >/dev/null 2>&1 || /etc/rc.d/dhcpcd onestart >/dev/null 2>&1 || true"
    return f"""#!/bin/sh
set -e
_nic="$(ifconfig -l 2>/dev/null | tr ' ' '\n' | grep -v '^lo' | head -n 1)"
[ -n "${{_nic}}" ] || _nic="vioif0"
if [ -f /boot.cfg ]; then
	sed -i.bak '/^consdev=/d' /boot.cfg 2>/dev/null || true
	printf 'consdev=com0,115200\n' >> /boot.cfg
fi
cat << 'RCEOF' >> /etc/rc.conf
hostname="{vm_name}"
sshd=YES
{net_cfg}
resize_gpt=NO
resize_root=NO
RCEOF
sed -i.bak "s/\\${{_nic}}/${{_nic}}/g" /etc/rc.conf 2>/dev/null || true
grep -q '^nameserver ' /etc/resolv.conf 2>/dev/null || printf 'nameserver 1.1.1.1\nnameserver 9.9.9.9\n' > /etc/resolv.conf
printf 'PermitRootLogin prohibit-password\nAcceptEnv HOST_OS LC_RAW_TTY\n' >> /etc/ssh/sshd_config
mkdir -p /root/.ssh && chmod 0700 /root/.ssh
printf '%s\n' '{q_key}' > /root/.ssh/authorized_keys
chmod 0600 /root/.ssh/authorized_keys
id '{q_user}' >/dev/null 2>&1 || useradd -m -G wheel -s /bin/sh '{q_user}'
mkdir -p '/home/{q_user}/.ssh' && chmod 0700 '/home/{q_user}/.ssh'
cp /root/.ssh/authorized_keys '/home/{q_user}/.ssh/authorized_keys'
chown -R '{q_user}:wheel' '/home/{q_user}/.ssh' 2>/dev/null || chown -R '{q_user}:users' '/home/{q_user}/.ssh'
chmod 0600 '/home/{q_user}/.ssh/authorized_keys'
{net_cmd}
/etc/rc.d/sshd restart >/dev/null 2>&1 || /etc/rc.d/sshd onestart >/dev/null 2>&1 || true
rm -f /tmp/prov.sh
printf '__NB_PROVISION_%s__\n' 'OK'
"""


class SerialConsole:
    def __init__(self, dev, deadline):
        self.dev, self.deadline, self.fd, self.buf = dev, deadline, None, b""
        self.win_pipe = os.name == "nt" and dev.startswith("\\\\.\\pipe\\")
        self.tcp_addr = dev[4:] if dev.startswith("tcp:") else None
        self.unix_sock = dev[5:] if dev.startswith("unix:") else None
        self.sock = None
        self._k32 = self._init_win_k32() if self.win_pipe else None

    @staticmethod
    def _init_win_k32():
        from ctypes import wintypes as wt
        k = ctypes.WinDLL("kernel32", use_last_error=True)
        h_t, d_t, v_t, p_t = wt.HANDLE, wt.DWORD, ctypes.c_void_p, ctypes.POINTER(wt.DWORD)
        for name, args, res in (
            ("CreateFileW", [wt.LPCWSTR, d_t, d_t, v_t, d_t, d_t, h_t], h_t),
            ("PeekNamedPipe", [h_t, v_t, d_t, p_t, p_t, p_t], wt.BOOL),
            ("ReadFile", [h_t, v_t, d_t, p_t, v_t], wt.BOOL),
            ("WriteFile", [h_t, v_t, d_t, p_t, v_t], wt.BOOL),
            ("CloseHandle", [h_t], wt.BOOL),
        ):
            fn = getattr(k, name)
            fn.argtypes, fn.restype = args, res
        return k

    def _win_open(self):
        invalid, last_err = ctypes.c_void_p(-1).value, 0
        while time.monotonic() < self.deadline:
            h = self._k32.CreateFileW(self.dev, 0xC0000000, 0, None, 3, 0, None)
            if h and h != invalid:
                self.fd = h
                return
            last_err = ctypes.get_last_error()
            if last_err not in _PIPE_RETRY_ERRS:
                raise TimeoutError(f"Erro permanente abrindo named pipe {self.dev} (err={last_err}).")
            time.sleep(0.25)
        raise TimeoutError(f"Timeout aguardando named pipe {self.dev} (err={last_err}).")

    def _win_reconnect(self):
        if self.fd is not None:
            self._k32.CloseHandle(self.fd)
            self.fd = None
        time.sleep(0.25)
        self._win_open()

    def _sock_open(self):
        while time.monotonic() < self.deadline:
            try:
                if self.tcp_addr:
                    host, port = self.tcp_addr.rsplit(":", 1)
                    s = socket.create_connection((host, int(port)), timeout=2.0)
                else:
                    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    s.settimeout(2.0)
                    s.connect(self.unix_sock)
                s.setblocking(False)
                self.sock = s
                return
            except OSError:
                time.sleep(0.25)
        raise TimeoutError(f"Timeout aguardando socket serial {self.dev}.")

    def __enter__(self):
        if self.tcp_addr or self.unix_sock:
            self._sock_open()
            return self
        if self.win_pipe:
            self._win_open()
            return self
        while time.monotonic() < self.deadline:
            if os.path.exists(self.dev):
                try:
                    self.fd = os.open(self.dev, os.O_RDWR | os.O_NONBLOCK | os.O_NOCTTY)
                    if tty is not None: tty.setraw(self.fd)
                    return self
                except OSError:
                    self.fd = None
            select.select([], [], [], 0.25)
        raise TimeoutError(f"Timeout aguardando dispositivo serial {self.dev}.")

    def __exit__(self, exc_type, exc, tb):
        if self.sock is not None:
            try:
                self.sock.close()
            except OSError:
                pass
            self.sock = None
        if self.fd is not None:
            try:
                self._k32.CloseHandle(self.fd) if self.win_pipe else os.close(self.fd)
            except OSError:
                pass
            self.fd = None

    def reopen(self):
        if self.sock is not None or self.win_pipe or not self.dev:
            return
        if self.fd is not None:
            try:
                os.close(self.fd)
            except OSError:
                pass
            self.fd = None
        while time.monotonic() < self.deadline:
            if os.path.exists(self.dev):
                try:
                    self.fd = os.open(self.dev, os.O_RDWR | os.O_NONBLOCK | os.O_NOCTTY)
                    if tty is not None:
                        tty.setraw(self.fd)
                    return
                except OSError:
                    self.fd = None
            select.select([], [], [], 0.25)

    def _read_available(self, timeout):
        if self.sock is not None:
            r, _, _ = select.select([self.sock], [], [], timeout)
            if not r: return b""
            try: return self.sock.recv(4096)
            except OSError: return b""
        if self.win_pipe:
            end, avail = time.monotonic() + timeout, ctypes.c_uint32(0)
            while True:
                if not self._k32.PeekNamedPipe(self.fd, None, 0, None, ctypes.byref(avail), None):
                    if ctypes.get_last_error() in _PIPE_DROP_ERRS and time.monotonic() < self.deadline:
                        self._win_reconnect()
                        continue
                    return b""
                if avail.value > 0:
                    size = min(avail.value, 4096)
                    buf, nread = ctypes.create_string_buffer(size), ctypes.c_uint32(0)
                    if self._k32.ReadFile(self.fd, buf, size, ctypes.byref(nread), None):
                        return buf.raw[:nread.value]
                    if ctypes.get_last_error() in _PIPE_DROP_ERRS and time.monotonic() < self.deadline:
                        self._win_reconnect()
                        continue
                    return b""
                if time.monotonic() >= end: return b""
                time.sleep(0.02)
        r, _, _ = select.select([self.fd], [], [], timeout)
        if not r: return b""
        try: return os.read(self.fd, 4096)
        except OSError: return b""

    def _drain_echo(self):
        while True:
            chunk = self._read_available(0.02)
            if not chunk: break
            self.buf = (self.buf + chunk)[-8192:]

    def write_frame(self, data):
        offset = 0
        while offset < len(data):
            rem = self.deadline - time.monotonic()
            if rem <= 0: raise TimeoutError("Timeout escrevendo no console serial.")
            part = data[offset:offset + 8]
            if self.sock is not None:
                _, w, _ = select.select([], [self.sock], [], min(1.0, rem))
                if not w: continue
                written = self.sock.send(part)
            elif self.win_pipe:
                nw, wbuf = ctypes.c_uint32(0), ctypes.create_string_buffer(part, len(part))
                if not self._k32.WriteFile(self.fd, wbuf, len(part), ctypes.byref(nw), None):
                    err = ctypes.get_last_error()
                    if err in _PIPE_DROP_ERRS and time.monotonic() < self.deadline:
                        self._win_reconnect()
                        continue
                    raise TimeoutError(f"Falha escrevendo no named pipe serial (err={err}).")
                written = nw.value
            else:
                _, w, _ = select.select([], [self.fd], [], min(1.0, rem))
                if not w: continue
                written = os.write(self.fd, part)
            if written > 0:
                offset += written
                self._drain_echo()

    def expect(self, patterns, poke_interval=None, poke_bytes=b"\r"):
        last_rx = time.monotonic()
        while time.monotonic() < self.deadline:
            tail = self.buf[-256:]
            for pat in patterns:
                if pat in tail:
                    self.buf = b""
                    return pat
            rem = min(1.0, self.deadline - time.monotonic())
            if rem <= 0: break
            chunk = self._read_available(rem)
            if chunk:
                self.buf = (self.buf + chunk)[-8192:]
                last_rx = time.monotonic()
            elif poke_interval and poke_bytes and (time.monotonic() - last_rx) >= poke_interval:
                last_rx = time.monotonic()
                self.write_frame(poke_bytes)
        raise TimeoutError(f"Timeout aguardando {patterns!r} (tail={self.buf[-200:]!r}).")

    def run_cmd(self, cmd):
        self.write_frame(cmd.encode("ascii") + b"\r")
        self.expect([b"# "])


def _boot_to_shell(con):
    # Handle multiple boot cycles (for example automatic reboot after resize_root).
    send = con.write_frame if (con.win_pipe or con.sock is not None) else (lambda b: os.write(con.fd, b))
    while True:
        pats = [b"Choose an option", b"starting in", b"rebooting...", b"\n> ", b"login:"]
        pat = con.expect(pats, poke_interval=15.0)
        if pat == b"login:":
            break
        if pat == b"rebooting...":
            con.buf = b""
            continue
        if pat in (b"Choose an option", b"starting in"):
            send(b"3")
            after = con.expect([b"> ", b"login:"], poke_interval=15.0)
            if after == b"login:":
                break
        send(b"consdev com0,115200\r")
        if con.expect([b"> ", b"login:"], poke_interval=15.0) == b"login:":
            break
        send(b"boot\r")
    con.write_frame(b"root\r")
    while True:
        pat = con.expect([b"Terminal type?", b"Password:", b"# "])
        if pat == b"Terminal type?": con.write_frame(b"vt100\r")
        elif pat == b"Password:": con.write_frame(b"\r")
        else: break


def _deliver_and_run(con, script_text):
    script_bytes = script_text.encode("utf-8")
    digest = hashlib.sha256(script_bytes).hexdigest()
    b64 = base64.b64encode(script_bytes).decode("ascii")
    con.run_cmd(": > /tmp/p.b64")
    for i in range(0, len(b64), 80):
        con.run_cmd(f"printf '%s' '{b64[i:i + 80]}' >> /tmp/p.b64")
    verify_exec = (
        "base64 -d /tmp/p.b64 > /tmp/prov.sh && rm -f /tmp/p.b64 && "
        f'[ "$(cksum -a sha256 -q /tmp/prov.sh)" = "{digest}" ] && sh /tmp/prov.sh'
    )
    con.write_frame(verify_exec.encode("ascii") + b"\r")
    con.expect([b"__NB_PROVISION_OK__"])


def main():
    if len(sys.argv) < 7:
        sys.stderr.write("Uso: netbsd-provision.py <nmdm|pipe> <vm> <user> <pubkey> <ip> <gw> [timeout]\n")
        return 1
    dev, vm_name, vm_user, pubkey, vm_ip, gw_ip = sys.argv[1:7]
    deadline = time.monotonic() + (int(sys.argv[7]) if len(sys.argv) > 7 else 480)
    try:
        with SerialConsole(dev, deadline) as con:
            _boot_to_shell(con)
            _deliver_and_run(con, _build_script(vm_name, vm_user, pubkey, vm_ip, gw_ip))
        return 0
    except TimeoutError as exc:
        sys.stderr.write(f"{exc}\n")
        return 1


if __name__ == "__main__":
    sys.exit(main())
