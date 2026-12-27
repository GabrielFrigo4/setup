#!/usr/bin/env python3
# ----------------------------------------------------------------
# Provisioner: OpenBSD QEMU Serial Autoinstall Feeder (No guestfwd)
# ----------------------------------------------------------------
"""Drive OpenBSD bsd.rd autoinstall(8) prompt via QEMU TCP serial."""

from __future__ import annotations

import socket
import sys
import time
from pathlib import Path


def _connect_serial(host: str, port: int, deadline: float) -> socket.socket:
    """Retry connecting to QEMU's TCP serial chardev until deadline."""
    last_err: OSError | None = None
    while time.monotonic() < deadline:
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.settimeout(2.0)
        try:
            sock.connect((host, port))
            sock.settimeout(0.5)
            return sock
        except OSError as exc:
            last_err = exc
            sock.close()
            time.sleep(0.25)
    raise RuntimeError(f"Serial TCP {host}:{port} unavailable: {last_err}")


def _http_served_ok(http_log: Path) -> bool:
    """Return True once the guest (not host pre-check) fetches install.conf."""
    if not http_log.is_file():
        return False
    text = http_log.read_text(encoding="utf-8", errors="ignore")
    hits = [
        line for line in text.splitlines()
        if "install.conf" in line and '" 200 ' in line
    ]
    return len(hits) >= 2


def main() -> int:
    if len(sys.argv) < 4:
        sys.stderr.write(
            "usage: openbsd-qemu-serial.py <port> <install_url> <http_log> [timeout_s]\n"
        )
        return 2

    ser_port = int(sys.argv[1])
    install_url = sys.argv[2]
    http_log = Path(sys.argv[3])
    timeout_s = int(sys.argv[4]) if len(sys.argv) >= 5 else 150
    deadline = time.monotonic() + timeout_s

    sock = _connect_serial("127.0.0.1", ser_port, min(deadline, time.monotonic() + 20))
    buf = ""
    sent_mode = False
    sent_url = False
    sent_proxy = False
    sent_nic = False
    sent_ipv4 = False
    sent_ipv6 = False

    def send(line: str, label: str) -> None:
        sys.stderr.write(f"[ob-serial] -> {label}\n")
        sys.stderr.flush()
        sock.sendall((line + "\r").encode("ascii"))
        time.sleep(0.15)

    try:
        while time.monotonic() < deadline:
            if sent_url and _http_served_ok(http_log):
                sys.stderr.write("[ob-serial] install.conf delivered via HTTP 200.\n")
                return 0
            try:
                chunk = sock.recv(4096)
                if not chunk:
                    time.sleep(0.2)
                    continue
                text = chunk.decode("utf-8", errors="ignore")
                buf = (buf + text)[-4096:]
            except socket.timeout:
                continue
            except OSError:
                time.sleep(0.2)
                continue

            low = buf.lower()
            if not sent_mode and "(i)nstall, (u)pgrade, (a)utoinstall or (s)hell?" in low:
                time.sleep(0.5)
                send("a", "autoinstall (a)")
                sent_mode = True
                buf = ""
            elif sent_mode and not sent_url:
                if "response file location" in low:
                    send(install_url, install_url)
                    sent_url = True
                    buf = ""
                elif not sent_nic and "which network interface do you wish to configure" in low:
                    send("", "default interface")
                    sent_nic = True
                    buf = ""
                elif not sent_ipv4 and "ipv4 address for" in low:
                    send("autoconf", "autoconf")
                    sent_ipv4 = True
                    buf = ""
                elif not sent_ipv6 and "ipv6 address for" in low:
                    send("none", "none (ipv6)")
                    sent_ipv6 = True
                    buf = ""
                elif not sent_proxy and "http proxy url" in low:
                    send("none", "none (proxy)")
                    sent_proxy = True
                    buf = ""
            elif sent_url and "response file location" in low:
                sys.stderr.write("[ob-serial] autoinstall re-prompted for response file.\n")
                return 1
        sys.stderr.write(f"[ob-serial] timeout waiting for install.conf delivery ({timeout_s}s).\n")
        return 1
    finally:
        sock.close()


if __name__ == "__main__":
    raise SystemExit(main())
