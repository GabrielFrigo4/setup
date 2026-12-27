#!/usr/bin/env python3
"""Atomic config, OAuth keyring sync, and workspace trust helpers for antigravity-remote."""

import json
import os
import subprocess
import sys
import tempfile


def _write_atomic(path: str, payload: bytes) -> None:
    parent = os.path.dirname(path)
    os.makedirs(parent, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=".ag.", suffix=".tmp", dir=parent)
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(payload)
        os.chmod(tmp_path, 0o600)
        os.replace(tmp_path, path)
    except Exception:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise


def _load_json_dict(path: str) -> dict:
    if not os.path.exists(path):
        return {}
    with open(path, "r", encoding="utf-8") as fh:
        raw = fh.read().strip()
        if not raw:
            return {}
        loaded = json.loads(raw)
        return loaded if isinstance(loaded, dict) else {}


def set_hostname(cfg_path: str, remote_name: str) -> str:
    data = _load_json_dict(cfg_path)
    user_settings = data.get("userSettings")
    if not isinstance(user_settings, dict):
        user_settings = {}
        data["userSettings"] = user_settings
    changed = user_settings.get("cliRemoteControlHostname") != remote_name
    if changed:
        user_settings["cliRemoteControlHostname"] = remote_name
    if "remoteControlHostname" in user_settings:
        user_settings.pop("remoteControlHostname", None)
        changed = True
    if changed:
        body = (json.dumps(data, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
        _write_atomic(cfg_path, body)
    return "1" if changed else "0"


def sync_token(tok_path: str) -> str:
    proc = subprocess.run(
        ["secret-tool", "lookup", "service", "gemini", "username", "antigravity"],
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0 or not proc.stdout.strip():
        return "missing"
    payload = json.loads(proc.stdout.decode("utf-8"))
    if not isinstance(payload, dict) or "token" not in payload:
        return "invalid"
    _write_atomic(tok_path, proc.stdout.strip() + b"\n")
    return "synced"


def trust_workspace(cfg_path: str, workdir: str) -> str:
    data = _load_json_dict(cfg_path)
    trusted = data.get("trustedWorkspaces")
    if not isinstance(trusted, list):
        trusted = []
    changed = workdir not in trusted
    if changed:
        trusted.append(workdir)
        data["trustedWorkspaces"] = trusted
        body = (json.dumps(data, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
        _write_atomic(cfg_path, body)
    return "1" if changed else "0"


def main() -> int:
    if len(sys.argv) < 3:
        sys.stderr.write("usage: antigravity-remote-cfg.py <hostname|token|trust> <path> [value]\n")
        return 2
    cmd, path = sys.argv[1], sys.argv[2]
    if cmd == "hostname" and len(sys.argv) >= 4:
        print(set_hostname(path, sys.argv[3]))
    elif cmd == "token":
        print(sync_token(path))
    elif cmd == "trust" and len(sys.argv) >= 4:
        print(trust_workspace(path, sys.argv[3]))
    else:
        sys.stderr.write(f"unknown command: {cmd}\n")
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
