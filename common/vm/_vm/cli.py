# ----------------------------------------------------------------
# Module: CLI Dispatcher for Setup/common/vm Thin Shell Wrappers
# ----------------------------------------------------------------
"""Subcommand entrypoint invoked by POSIX shell wrappers via python3 -B -m _vm.cli."""

from __future__ import annotations

__lazy_modules__ = [
    "_vm.cidata",
    "_vm.create",
    "_vm.defaults",
    "_vm.images",
    "_vm.profile",
    "_vm.state",
    "_vm.ui",
]

import os
import sys

import _compat

from . import cidata, create, defaults, images, state, ui
from .profile import ProvisionProfile, valid_setup_profile


def _cmd_defaults(args: list[str]) -> int:
    if not args:
        return 1
    sub = args[0]
    rest = args[1:]
    if sub == "host-arch":
        print(defaults.host_arch())
        return 0
    if sub == "default-user" and rest:
        distro = rest[1] if len(rest) > 1 else ""
        print(defaults.default_user(rest[0], distro))
        return 0
    if sub == "default-ip" and rest:
        print(defaults.default_ip(rest[0]))
        return 0
    if sub == "default-gw":
        print(defaults.default_gw())
        return 0
    if sub == "image-cache-dir":
        print(defaults.image_cache_dir())
        return 0
    if sub == "find-ssh-pubkey":
        key = defaults.find_ssh_pubkey()
        if key is None:
            return 1
        print(key)
        return 0
    if sub == "find-vault-key":
        key = defaults.find_vault_key()
        if key is None:
            return 1
        print(key)
        return 0
    if sub == "validate-share-dir":
        sdir = rest[0] if rest else ""
        mode = rest[1] if len(rest) > 1 else "rw"
        valid = defaults.validate_share_dir(sdir, mode)
        if valid is None:
            return 1
        print(valid)
        return 0
    if sub == "require-bare-metal":
        op = rest[0] if rest else "vm"
        return 0 if defaults.require_bare_metal(op) else 1
    ui.err(f"Subcomando defaults desconhecido: {sub}")
    return 1


def _cmd_state(args: list[str]) -> int:
    if not args:
        return 1
    sub = args[0]
    rest = args[1:]
    if sub == "dir":
        print(state.state_dir())
        return 0
    if sub == "save" and len(rest) >= 4:
        port = rest[4] if len(rest) > 4 else "22"
        backend = rest[5] if len(rest) > 5 else ""
        distro = rest[6] if len(rest) > 6 else ""
        state.state_save(rest[0], rest[1], rest[2], rest[3], port, backend, distro)
        return 0
    if sub == "read" and len(rest) >= 2:
        val = state.state_read(rest[0], rest[1])
        if val:
            print(val)
        return 0
    if sub == "delete" and rest:
        state.state_delete(rest[0])
        return 0
    if sub == "alloc-ip" and len(rest) >= 2:
        print(state.alloc_ip(rest[0], rest[1]))
        return 0
    ui.err(f"Subcomando state desconhecido ou incompleto: {sub}")
    return 1


def _cmd_profile(args: list[str]) -> int:
    if not args:
        return 1
    sub = args[0]
    rest = args[1:]
    prof = ProvisionProfile.from_env()
    if sub == "reset":
        prof.reset()
        print(prof.to_shell_assignments())
        return 0
    if sub == "valid-setup":
        return 0 if valid_setup_profile(rest[0] if rest else "") else 1
    if sub == "apply-preset":
        if not prof.apply_preset(rest[0] if rest else ""):
            return 1
        print(prof.to_shell_assignments())
        return 0
    if sub == "apply-with":
        if not prof.apply_with(rest[0] if rest else ""):
            return 1
        print(prof.to_shell_assignments())
        return 0
    if sub == "apply-setup":
        if not prof.apply_setup(rest[0] if rest else ""):
            return 1
        print(prof.to_shell_assignments())
        return 0
    if sub == "is-virgin":
        return 0 if prof.is_virgin() else 1
    if sub == "layers":
        print(prof.layers_str(include_vault=(rest[:1] == ["1"])))
        return 0
    if sub == "summary":
        print(prof.summary())
        return 0
    if sub == "boot-flags":
        print(prof.to_boot_flags())
        return 0
    if sub == "prompt":
        prof.prompt_interactive(rest[0] if rest else "guest")
        print(prof.to_shell_assignments())
        return 0
    if sub == "consume-flag":
        if rest and rest[0] == "--":
            rest = rest[1:]
        try:
            matched, consumed = prof.consume_flag(rest)
        except ValueError:
            return 2
        if not matched:
            return 1
        print(prof.to_shell_assignments(shift=consumed))
        return 0
    ui.err(f"Subcomando profile desconhecido: {sub}")
    return 1


def main(argv: list[str] | None = None) -> int:
    """Dispatch a single CLI invocation."""
    _compat.configure_utf8_stdio()
    args = list(sys.argv[1:] if argv is None else argv)
    if not args:
        ui.err("Uso: python3 -B -m _vm.cli <create|images|state|profile|defaults|...>")
        return 1
    cmd = args[0]
    rest = args[1:]
    if cmd == "create":
        return create.run_cli(rest)
    if cmd == "images":
        return images.run_cli(rest)
    if cmd == "defaults":
        return _cmd_defaults(rest)
    if cmd == "state":
        return _cmd_state(rest)
    if cmd == "profile":
        return _cmd_profile(rest)
    if cmd == "pack-iso" and len(rest) >= 2:
        label = rest[2] if len(rest) > 2 else "cidata"
        return 0 if cidata.pack_iso(rest[0], rest[1], label) else 1
    if cmd == "cidata" and len(rest) >= 6:
        mac = rest[6] if len(rest) > 6 else ""
        srv_raw = rest[7] if len(rest) > 7 and rest[7] else ""
        if srv_raw:
            is_srv = srv_raw.lower() in ("1", "true", "yes", "server")
        else:
            is_srv = (
                os.environ.get("VM_SERVER") == "1"
                or os.environ.get("VM_NOPASS") == "0"
            )
        distro = rest[8] if len(rest) > 8 and rest[8] else os.environ.get("VM_DISTRO", "")
        ok = cidata.build_cidata_iso(
            rest[0],
            rest[1],
            rest[2],
            rest[3],
            rest[4],
            rest[5],
            mac,
            server=is_srv,
            distro=distro,
        )
        return 0 if ok else 1
    if cmd == "unattend" and len(rest) >= 5:
        ok = cidata.build_windows_unattend_iso(rest[0], rest[1], rest[2], rest[3], rest[4])
        return 0 if ok else 1
    if cmd == "virtio-iso":
        dry = rest[:1] == ["1"]
        res = images.resolve_virtio_win_iso(dry_run=dry)
        if res is None:
            return 1
        print(res)
        return 0
    if cmd == "windows-iso":
        iso_arg = rest[0] if rest else ""
        dry = len(rest) > 1 and rest[1] == "1"
        res = images.resolve_windows_iso(iso_arg=iso_arg, dry_run=dry)
        if res is None:
            return 1
        print(res)
        return 0
    ui.err(f"Comando desconhecido: {cmd}")
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
