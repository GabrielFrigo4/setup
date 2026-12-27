# ----------------------------------------------------------------
# Test: Unit Tests for Setup/common/vm Python Core (_vm)
# ----------------------------------------------------------------
"""Unit tests covering the stdlib core backing Setup/common/vm wrappers."""

from __future__ import annotations

import gzip
import hashlib
import io
import lzma
import os
import shlex
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

_vm_dir = Path(__file__).resolve().parent
if str(_vm_dir) not in sys.path:
    sys.path.insert(0, str(_vm_dir))

from _vm import cidata, cli, create, defaults, images, state, ui
from _vm.profile import ProvisionProfile, valid_setup_profile


class _FakeHttp:
    """In-memory HttpClient double for offline image resolution tests."""

    def __init__(
        self,
        texts: dict[str, str] | None = None,
        heads: dict[str, bool] | None = None,
        effective: dict[str, str] | None = None,
        payloads: dict[str, bytes] | None = None,
    ) -> None:
        self.texts = texts or {}
        self.heads = heads or {}
        self.effective = effective or {}
        self.payloads = payloads or {}
        self.downloads: list[str] = []

    def fetch_text(
        self, url: str, timeout: int = 10, user_agent: str | None = None
    ) -> str:
        return self.texts.get(url, "")

    def head_ok(self, url: str, timeout: int = 10) -> bool:
        return self.heads.get(url, False)

    def effective_url(
        self, url: str, timeout: int = 15, user_agent: str | None = None
    ) -> str:
        return self.effective.get(url, "")

    def download(
        self,
        url: str,
        dest_part: Path,
        timeout: int = 15,
        speed_limit: bool = True,
    ) -> bool:
        self.downloads.append(url)
        data = self.payloads.get(url)
        if data is None:
            return False
        dest_part.write_bytes(data)
        return True


class _FakeTty(io.StringIO):
    def __init__(self, initial: str = "", tty: bool = False) -> None:
        super().__init__(initial)
        self._tty = tty

    def isatty(self) -> bool:
        return self._tty


class UiTests(unittest.TestCase):
    def test_prompt_forced_interactive_keeps_stdout_clean(self) -> None:
        out, err = io.StringIO(), io.StringIO()
        with \
            mock.patch.dict(os.environ, {"HYP_FORCE_INTERACTIVE": "1"}, clear=False), \
            mock.patch.object(sys, "stdin", _FakeTty("4\n", tty=False)), \
            redirect_stdout(out), \
            redirect_stderr(err):
            answered, val = ui.prompt("Escolha: ", "3")
        self.assertTrue(answered)
        self.assertEqual(val, "4")
        self.assertEqual(out.getvalue(), "")
        self.assertIn("Escolha: ", err.getvalue())

    def test_emit_raw_tty_keeps_color_without_icons(self) -> None:
        base = {"TERM": "xterm-256color"}
        for env_extra, expect_ansi, expect_icon in (
            ({}, True, True),
            ({"RAW_TTY": "1"}, True, False),
            ({"LC_RAW_TTY": "true"}, True, False),
            ({"NO_ICONS": "1"}, True, False),
            ({"TERM": "linux"}, True, False),
            ({"TERM": "linux", "RAW_TTY": "0"}, True, True),
            ({"FORCE_RAW_TTY": "1"}, True, False),
            ({"NO_COLOR": "1"}, False, False),
            ({"CLICOLOR": "0"}, False, False),
        ):
            buf = _FakeTty(tty=True)
            with mock.patch.dict(os.environ, {**base, **env_extra}, clear=True):
                ui.ok("pronto", stream=buf)
            rendered = buf.getvalue()
            self.assertEqual("\x1b[" in rendered, expect_ansi, env_extra)
            self.assertEqual("\u2714" in rendered, expect_icon, env_extra)
            self.assertNotIn("\u2705", rendered, env_extra)
            self.assertEqual("OK" in rendered, not expect_icon, env_extra)
        pipe_buf = _FakeTty(tty=False)
        with mock.patch.dict(os.environ, base, clear=True):
            ui.ok("pronto", stream=pipe_buf)
        self.assertEqual(pipe_buf.getvalue(), "  OK pronto\n")
        self.assertEqual(ui.os_icon("android", raw=True), "\uf17b ")
        self.assertEqual(f"1:{ui.os_icon('debian', stream=pipe_buf)}debian", "1:debian")

    def test_prompt_eof_returns_default(self) -> None:
        out, err = io.StringIO(), io.StringIO()
        with \
            mock.patch.dict(os.environ, {"UI_FORCE_INTERACTIVE": "1"}, clear=False), \
            mock.patch.object(sys, "stdin", _FakeTty("", tty=False)), \
            redirect_stdout(out), \
            redirect_stderr(err):
            answered, val = ui.prompt("Escolha: ", "env")
        self.assertTrue(answered)
        self.assertEqual(val, "env")
        self.assertEqual(out.getvalue(), "")

    def test_prompt_non_interactive_fails_closed(self) -> None:
        env = {
            k: v
            for k, v in os.environ.items()
            if k not in ("HYP_FORCE_INTERACTIVE", "UI_FORCE_INTERACTIVE")
        }
        out, err = _FakeTty(tty=False), _FakeTty(tty=False)
        with \
            mock.patch.dict(os.environ, env, clear=True), \
            mock.patch.object(sys, "stdin", _FakeTty("s\n", tty=False)), \
            redirect_stdout(out), \
            redirect_stderr(err):
            self.assertFalse(ui.is_interactive())
            answered, val = ui.prompt("Pergunta: ", "def")
            confirmed = ui.confirm("Prosseguir?")
        self.assertFalse(answered)
        self.assertEqual(val, "def")
        self.assertFalse(confirmed)
        self.assertEqual(out.getvalue(), "")
        self.assertEqual(err.getvalue(), "")

    def test_confirm_accepts_s_and_y(self) -> None:
        for answer, expected in (("s\n", True), ("Y\n", True), ("n\n", False), ("\n", False)):
            out, err = io.StringIO(), io.StringIO()
            with \
                mock.patch.dict(os.environ, {"HYP_FORCE_INTERACTIVE": "1"}, clear=False), \
                mock.patch.object(sys, "stdin", _FakeTty(answer, tty=False)), \
                redirect_stdout(out), \
                redirect_stderr(err):
                self.assertEqual(ui.confirm("Ok?"), expected)
            self.assertEqual(out.getvalue(), "")

    def test_prompt_tty_and_stderr_fallback(self) -> None:
        out, err = _FakeTty(tty=False), _FakeTty(tty=True)
        env = {
            k: v
            for k, v in os.environ.items()
            if k not in ("HYP_FORCE_INTERACTIVE", "UI_FORCE_INTERACTIVE")
        }
        with \
            mock.patch.dict(os.environ, env, clear=True), \
            mock.patch.object(ui, "has_tty", return_value=False), \
            mock.patch.object(sys, "stdin", _FakeTty("ok\n", tty=True)), \
            redirect_stdout(out), \
            redirect_stderr(err):
            self.assertTrue(ui.is_interactive())
            answered, val = ui.prompt("Q: ", "x")
        self.assertTrue(answered)
        self.assertEqual(val, "ok")
        self.assertEqual(out.getvalue(), "")
        self.assertIn("Q: ", err.getvalue())


class DefaultsTests(unittest.TestCase):
    def test_names_users_ips_and_gateway(self) -> None:
        with mock.patch.dict(os.environ, {}, clear=True):
            self.assertEqual(defaults.default_name("lx"), "debian")
            self.assertEqual(defaults.default_name("lx", "rocky"), "rocky")
            self.assertEqual(defaults.default_user("lx", "rocky"), "rocky")
            self.assertEqual(defaults.default_name("lx", "alpine"), "alpine")
            self.assertEqual(defaults.default_user("lx", "alpine"), "alpine")
            self.assertEqual(defaults.default_name("lx", "arch"), "arch")
            self.assertEqual(defaults.default_user("lx", "arch"), "arch")
            self.assertEqual(defaults.default_name("lx", "artix"), "artix")
            self.assertEqual(defaults.default_user("lx", "artix"), "artix")
            self.assertEqual(defaults.default_user("fb"), "freebsd")
            self.assertEqual(defaults.default_user("ix"), "omnios")
            self.assertEqual(defaults.default_ip("lx"), "192.168.8.2")
            self.assertEqual(defaults.default_ip("fb"), "192.168.8.3")
            self.assertEqual(defaults.default_ip("unknown"), "")
            self.assertEqual(defaults.default_gw(), "192.168.8.1")
        with mock.patch.dict(
            os.environ,
            {
                "FREEBSD_USER": "bsddev",
                "ROCKY_VM_NAME": "rk",
                "ALPINE_VM_NAME": "alp",
                "ALPINE_HOST_USER": "alpuser",
                "ARCH_VM_NAME": "ar",
                "ARCH_HOST_USER": "aruser",
                "ARTIX_VM_NAME": "ax",
                "ARTIX_HOST_USER": "axuser",
                "LINUX_HOST_GATEWAY": "10.0.0.1",
            },
            clear=True,
        ):
            self.assertEqual(defaults.default_user("fb"), "bsddev")
            self.assertEqual(defaults.default_name("lx", "rocky"), "rk")
            self.assertEqual(defaults.default_name("lx", "alpine"), "alp")
            self.assertEqual(defaults.default_user("lx", "alpine"), "alpuser")
            self.assertEqual(defaults.default_name("lx", "arch"), "ar")
            self.assertEqual(defaults.default_user("lx", "arch"), "aruser")
            self.assertEqual(defaults.default_name("lx", "artix"), "ax")
            self.assertEqual(defaults.default_user("lx", "artix"), "axuser")
            self.assertEqual(defaults.default_gw(), "10.0.0.1")

    def test_validate_share_dir(self) -> None:
        err = io.StringIO()
        with redirect_stderr(err):
            self.assertIsNone(defaults.validate_share_dir("/", "rw"))
            self.assertIsNone(defaults.validate_share_dir("///", "rw"))
        self.assertIn("bloqueada", err.getvalue())
        self.assertEqual(defaults.validate_share_dir("/", "ro"), "/")
        self.assertEqual(defaults.validate_share_dir("/tmp/work/", "rw"), "/tmp/work")

    def test_detect_virt_env_and_bare_metal_guard(self) -> None:
        with mock.patch.dict(os.environ, {"SHELL_VIRT_ENV_OVERRIDE": "bare-metal"}):
            self.assertEqual(defaults.detect_virt_env(), "bare-metal")
            self.assertTrue(defaults.require_bare_metal("vm-create"))
        err = io.StringIO()
        with \
            mock.patch.dict(os.environ, {"SHELL_VIRT_ENV_OVERRIDE": "vm"}), \
            redirect_stderr(err):
            self.assertFalse(defaults.require_bare_metal("vm-create"))
        self.assertIn("vm", err.getvalue())

    def test_cpu_supports_x86_64_v3(self) -> None:
        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "x86_64", "SETUP_CPU_FLAGS_OVERRIDE": ""},
        ):
            self.assertTrue(defaults.cpu_supports_x86_64_v3())
        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "x86_64", "SETUP_CPU_FLAGS_OVERRIDE": "sse4_2 avx"},
        ):
            self.assertFalse(defaults.cpu_supports_x86_64_v3())
            err = io.StringIO()
            with redirect_stderr(err):
                defaults.warn_x86_64_v3("Rocky Linux")
            self.assertIn("x86-64-v3", err.getvalue())
        v3 = "sse3 lahf_lm cx16 popcnt sse4_1 sse4_2 ssse3 avx avx2 bmi1 bmi2 f16c fma lzcnt movbe osxsave"
        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "x86_64", "SETUP_CPU_FLAGS_OVERRIDE": v3},
        ):
            self.assertTrue(defaults.cpu_supports_x86_64_v3())
        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "arm64", "SETUP_CPU_FLAGS_OVERRIDE": "neon"},
        ):
            self.assertTrue(defaults.cpu_supports_x86_64_v3())
            self.assertEqual(defaults.host_arch(), "arm64")

    def test_find_ssh_pubkey_and_vault_key(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            pub = Path(tmp) / "id_ed25519.pub"
            pub.write_text("ssh-ed25519 AAAATEST user@host\nsecond\n", encoding="utf-8")
            vkey = Path(tmp) / "vault.key"
            vkey.write_text("placeholder\n", encoding="utf-8")
            with mock.patch.dict(
                os.environ, {"VM_SSH_PUBKEY": str(pub), "VAULT_KEY_PATH": str(vkey)}
            ):
                self.assertEqual(defaults.find_ssh_pubkey(), "ssh-ed25519 AAAATEST user@host")
                self.assertEqual(defaults.find_vault_key(), str(vkey))


class StateTests(unittest.TestCase):
    def test_save_read_delete_and_alloc_ip(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.dict(os.environ, {"XDG_STATE_HOME": tmp}, clear=False):
                self.assertEqual(state.alloc_ip("lx", "debian"), "192.168.8.2")
                state.state_save("debian", "lx", "debian", "192.168.8.2", "22", "linux")
                env_file = state.state_dir() / "debian.env"
                if os.name != "nt":
                    self.assertEqual(env_file.stat().st_mode & 0o777, 0o644)
                self.assertEqual(state.state_read("debian", "VM_IP"), "192.168.8.2")
                self.assertEqual(state.state_read("debian", "VM_BACKEND"), "linux")
                self.assertEqual(state.state_read("debian", "MISSING"), "")
                self.assertEqual(state.alloc_ip("lx", "debian"), "192.168.8.2")
                self.assertEqual(state.alloc_ip("lx", "debian-2"), "192.168.8.10")
                state.state_save("debian-2", "lx", "debian", "192.168.8.10", "22", "linux", "rocky")
                self.assertEqual(state.state_read("debian-2", "VM_DISTRO"), "rocky")
                self.assertEqual(cli.main(["state", "save", "prod", "lx", "gabriel", "192.168.8.20", "22", "linux", "Rocky"]), 0)
                self.assertEqual(state.state_read("prod", "VM_DISTRO"), "rocky")
                state.state_delete("prod")
                self.assertEqual(state.alloc_ip("lx", "debian-3"), "192.168.8.11")
                self.assertEqual(state.alloc_ip("wn", "windows"), "192.168.8.11")
                state.state_delete("debian-2")
                self.assertEqual(state.state_read("debian-2", "VM_IP"), "")
                self.assertEqual(state.alloc_ip("lx", "debian-3"), "192.168.8.10")


class ProfileTests(unittest.TestCase):
    def test_composable_layers_summary_and_empty(self) -> None:
        prof = ProvisionProfile()
        self.assertEqual(prof.summary(), "(shell,setup,profile) vault=no share=auto")
        self.assertFalse(prof.is_empty())
        self.assertEqual(prof.editors, "")
        prof.clear_layers()
        self.assertTrue(prof.is_empty())
        self.assertEqual(prof.share, 0)
        self.assertEqual(prof.to_boot_argv(), ["--with", "none", "--no-share"])
        prof.reset()
        self.assertTrue(valid_setup_profile("dev-host"))
        err = io.StringIO()
        with redirect_stderr(err):
            self.assertFalse(valid_setup_profile("nope"))

    def test_apply_with_and_setup(self) -> None:
        prof = ProvisionProfile()
        self.assertTrue(prof.apply_with("shell,setup:dev,editors:neovim,vault,share"))
        self.assertEqual(prof.layers_str(include_vault=False), "shell,setup:dev,editors:neovim")
        self.assertEqual(prof.layers_str(include_vault=True), "shell,setup:dev,vault,editors:neovim")
        self.assertEqual(prof.to_boot_flags(), "--with shell,setup:dev,vault,editors:neovim --share")
        self.assertTrue(prof.apply_setup("contest"))
        self.assertEqual(prof.setup_run, "contest")
        err = io.StringIO()
        with redirect_stderr(err):
            self.assertFalse(prof.apply_with("shell,unknown"))
            self.assertFalse(prof.apply_with("setup:invalid"))
            self.assertFalse(prof.apply_with("editors:invalid"))

    def test_consume_flag_and_shell_roundtrip(self) -> None:
        prof = ProvisionProfile()
        self.assertEqual(prof.consume_flag(["--editors=emacs,vim", "--ram", "4G"]), (True, 1))
        self.assertEqual(prof.explicit, 1)
        self.assertEqual(prof.editors, "emacs,vim")
        self.assertEqual(prof.consume_flag(["--setup=server"]), (True, 1))
        self.assertTrue(prof.is_server())
        self.assertEqual(prof.consume_flag(["--share-ro", "/tmp/data/"]), (True, 2))
        self.assertEqual(prof.share_mode, "ro")
        self.assertEqual(prof.share_dir, "/tmp/data")
        self.assertEqual(prof.to_boot_argv(), ["--with", "shell,setup:server,profile,editors:emacs,vim", "--share-ro", "--share-dir", "/tmp/data"])
        self.assertEqual(prof.consume_flag(["--unknown"]), (False, 0))
        self.assertEqual(prof.consume_flag(["--none"]), (True, 1))
        self.assertTrue(prof.is_empty())
        with self.assertRaises(ValueError):
            with redirect_stderr(io.StringIO()):
                prof.consume_flag(["--editors=bogus"])
        with self.assertRaises(ValueError):
            with redirect_stderr(io.StringIO()):
                prof.consume_flag(["--share", "/"])
        assignments = prof.to_shell_assignments(shift=2)
        parsed = dict(line.split("=", 1) for line in assignments.splitlines())
        unquoted = {k: shlex.split(v)[0] if v != "''" else "" for k, v in parsed.items()}
        self.assertEqual(unquoted["_prov_shift"], "2")
        restored = ProvisionProfile.from_env(unquoted)
        self.assertEqual(restored, prof)

    def test_prompt_interactive(self) -> None:
        prof = ProvisionProfile()
        out, err = io.StringIO(), io.StringIO()
        with \
            mock.patch.dict(os.environ, {"HYP_FORCE_INTERACTIVE": "1"}, clear=False), \
            mock.patch.object(sys, "stdin", _FakeTty("s\ns\ndev\ns\ns\ns\nneovim,vim\nn\n", tty=False)), \
            redirect_stdout(out), \
            redirect_stderr(err):
            prof.prompt_interactive("rocky")
        self.assertEqual(prof.shell, 1)
        self.assertEqual(prof.setup_clone, 1)
        self.assertEqual(prof.setup_run, "dev")
        self.assertEqual(prof.profile, 1)
        self.assertEqual(prof.editors, "neovim,vim")
        self.assertEqual(prof.vault, 1)
        self.assertEqual(out.getvalue(), "")
        self.assertIn("Shell? [S/n]:", err.getvalue())
        self.assertIn("↳ Receita", err.getvalue())
        self.assertIn("Editors? [s/N]:", err.getvalue())
        self.assertIn("↳ Editores", err.getvalue())
        self.assertIn("Agents? [s/N]:", err.getvalue())
        self.assertEqual(prof.agents, "")
        self.assertTrue(prof.apply_with("shell,editors:vim,agents:antigravity"))
        self.assertEqual(prof.agents, "antigravity")
        self.assertEqual(prof.consume_flag(["--agents"]), (True, 1))
        self.assertEqual(prof.agents, "antigravity")
        self.assertEqual(prof.consume_flag(["--agents=all"]), (True, 1))
        self.assertEqual(prof.agents, "all")
        self.assertEqual(prof.consume_flag(["--no-agents"]), (True, 1))
        self.assertEqual(prof.agents, "")
        import _vm
        self.assertEqual(_vm.MIN_PYTHON, (3, 11))
        with self.assertRaises(TypeError):
            defaults._NAME_DEFAULTS["xx"] = ((), "xx")
        compat_head = (_vm_dir / "_compat.py").read_text(encoding="utf-8").splitlines()[:5]
        self.assertTrue(any("template:sync" in line for line in compat_head))
        ui_head = (_vm_dir / "_ui.py").read_text(encoding="utf-8").splitlines()[:5]
        self.assertTrue(any("template:sync" in line for line in ui_head))


class ImagesTests(unittest.TestCase):
    def test_version_key_ordering(self) -> None:
        items = ["7.9", "7.10", "7.2", "10.0", "9.4"]
        self.assertEqual(
            sorted(items, key=images.version_key), ["7.2", "7.9", "7.10", "9.4", "10.0"]
        )

    def test_resolve_all_guests_and_rocky_v3_warning(self) -> None:
        http = _FakeHttp(
            texts={
                "https://deb.debian.org/debian/dists/stable/Release": "Codename: trixie\n",
                "https://cloud.debian.org/images/cloud/trixie/latest/": (
                    "debian-13-generic-amd64.qcow2 debian-12-generic-amd64.qcow2"
                ),
                "https://dl.rockylinux.org/pub/rocky/": 'href="9/" href="10/"',
                "https://download.freebsd.org/releases/VM-IMAGES/": (
                    'href="14.2-RELEASE/" href="15.0-RELEASE/"'
                ),
                "https://cdn.openbsd.org/pub/OpenBSD/": "7.6/ 7.7/",
                "https://cdn.openbsd.org/pub/OpenBSD/7.7/amd64/": "SHA256 bsd.rd",
                "https://cdn.netbsd.org/pub/NetBSD/images/": "",
                "https://ftp.netbsd.org/pub/NetBSD/images/": "10.0/ 10.1/",
                "https://downloads.omnios.org/media/stable/": (
                    "omnios-r151052.cloud.qcow2 omnios-r151054.bhyve.zst"
                ),
            }
        )
        deb = images.resolve_vm_image("lx", "amd64", "qcow2", client=http)
        self.assertIsNotNone(deb)
        assert deb is not None
        self.assertEqual(deb.img_name, "debian-13-generic-amd64.qcow2")
        self.assertEqual(deb.alg, "sha512")

        err = io.StringIO()
        with \
            mock.patch.dict( os.environ, {"SETUP_CPU_ARCH_OVERRIDE": "x86_64", "SETUP_CPU_FLAGS_OVERRIDE": "sse4_2"}, ), \
            redirect_stderr(err):
            rocky_v2 = images.resolve_vm_image("lx", "amd64", "qcow2", distro="rocky", client=http)
        self.assertIsNone(rocky_v2)
        self.assertIn("x86-64-v3", err.getvalue())

        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "x86_64", "SETUP_CPU_FLAGS_OVERRIDE": "sse4_2"},
        ):
            rocky_explicit = images.resolve_vm_image("lx", "amd64", "qcow2", distro="rocky", version="9", client=http)
        assert rocky_explicit is not None
        self.assertIn("Rocky-9-GenericCloud-Base.latest.x86_64.qcow2", rocky_explicit.img_name)

        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "x86_64", "SETUP_CPU_FLAGS_OVERRIDE": "sse3 lahf_lm cx16 popcnt sse4_1 sse4_2 ssse3 avx avx2 bmi1 bmi2 f16c fma lzcnt movbe osxsave"},
        ):
            rocky_v3 = images.resolve_vm_image("lx", "amd64", "qcow2", distro="rocky", client=http)
        assert rocky_v3 is not None
        self.assertIn("Rocky-10-GenericCloud-Base.latest.x86_64.qcow2", rocky_v3.img_name)

        fb = images.resolve_vm_image("fb", "arm64", "raw", fs="zfs", client=http)
        assert fb is not None
        self.assertEqual(
            fb.img_name, "FreeBSD-15.0-RELEASE-aarch64-BASIC-CLOUDINIT-zfs.raw.xz"
        )
        self.assertEqual(
            fb.final_name, "FreeBSD-15.0-RELEASE-aarch64-BASIC-CLOUDINIT-zfs.raw"
        )

        with mock.patch.object(images, "_is_windows_host", return_value=False):
            ob = images.resolve_vm_image("ob", "amd64", "raw", client=http)
        assert ob is not None
        self.assertEqual(ob.local_name, "openbsd-7.7-amd64-bsd.rd")
        self.assertEqual(ob.extra_name, "BOOTX64.EFI")

        nb = images.resolve_vm_image("nb", "amd64", "raw", client=http)
        assert nb is not None
        self.assertEqual(nb.img_name, "NetBSD-10.1-amd64-live.img.gz")
        self.assertIn("ftp.netbsd.org", nb.alt_url)

        ix_q = images.resolve_vm_image("ix", "amd64", "qcow2", client=http)
        ix_r = images.resolve_vm_image("ix", "amd64", "raw", client=http)
        assert ix_q is not None and ix_r is not None
        self.assertEqual(ix_q.img_name, "omnios-r151052.cloud.qcow2")
        self.assertEqual(ix_r.img_name, "omnios-r151054.bhyve.zst")

    def test_resolve_alpine_variants_and_mirror_fallback(self) -> None:
        listing_latest = (
            'href="alpine-3.25.0-x86_64-cloudinit-r0.qcow2" '
            'href="alpine-3.25.1-x86_64-cloudinit-r0.qcow2" '
            'href="alpine-3.25.1-x86_64-cloudinit-r0.qcow2.sha512" '
            'href="alpine-3.25.1-x86_64-metal-cloudinit-r0.qcow2" '
            'href="alpine-3.25.1-x86_64-tiny-r0.qcow2" '
            'href="alpine-3.25.1-aarch64-cloudinit-r0.vhd"'
        )
        listing_v324 = (
            'href="generic_alpine-3.24.1-x86_64-uefi-cloudinit-r0.qcow2" '
            'href="alpine-3.24.4-x86_64-cloudinit-r0.qcow2"'
        )
        http = _FakeHttp(
            texts={
                "https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/cloud/": listing_latest,
                "https://dl-cdn.alpinelinux.org/alpine/v3.24/releases/cloud/": listing_v324,
                "https://dl-cdn.alpinelinux.org/alpine/v3.23/releases/cloud/": "",
                "https://cdn.alpinelinux.org/v3.23/releases/cloud/": (
                    'href="nocloud_alpine-3.23.2-x86_64-uefi-cloudinit-r0.qcow2"'
                ),
            }
        )
        alp_q = images.resolve_vm_image("lx", "amd64", "qcow2", distro="alpine", client=http)
        assert alp_q is not None
        self.assertEqual(alp_q.img_name, "alpine-3.25.1-x86_64-cloudinit-r0.qcow2")
        self.assertEqual(alp_q.alg, "sha512")
        self.assertTrue(alp_q.chk_url.endswith(".qcow2.sha512"))
        self.assertIn("cdn.alpinelinux.org/latest-stable/releases/cloud/", alp_q.alt_url)

        alp_raw = images.resolve_vm_image("lx", "amd64", "raw", distro="alpine", client=http)
        assert alp_raw is not None
        self.assertEqual(alp_raw.img_name, "alpine-3.25.1-x86_64-cloudinit-r0.qcow2")

        alp_vhd = images.resolve_vm_image("lx", "arm64", "vhd", distro="alpine", client=http)
        assert alp_vhd is not None
        self.assertEqual(alp_vhd.img_name, "alpine-3.25.1-aarch64-cloudinit-r0.vhd")

        alp_24 = images.resolve_vm_image("lx", "amd64", "qcow2", distro="alpine", version="3.24", client=http)
        assert alp_24 is not None
        self.assertEqual(alp_24.img_name, "alpine-3.24.4-x86_64-cloudinit-r0.qcow2")

        alp_24_legacy = images.resolve_vm_image("lx", "amd64", "qcow2", distro="alpine", version="v3.24.1", client=http)
        assert alp_24_legacy is not None
        self.assertEqual(alp_24_legacy.img_name, "generic_alpine-3.24.1-x86_64-uefi-cloudinit-r0.qcow2")

        alp_mirror = images.resolve_vm_image("lx", "amd64", "qcow2", distro="alpine", version="3.23", client=http)
        assert alp_mirror is not None
        self.assertIn("cdn.alpinelinux.org/v3.23/releases/cloud/", alp_mirror.img_url)
        self.assertEqual(alp_mirror.img_name, "nocloud_alpine-3.23.2-x86_64-uefi-cloudinit-r0.qcow2")

        with redirect_stderr(io.StringIO()):
            self.assertIsNone(images.resolve_vm_image("lx", "amd64", "qcow2", distro="alpine", version="abc", client=http))
            self.assertIsNone(images.resolve_vm_image("lx", "amd64", "qcow2", distro="gentoo", client=http))

    def test_parse_and_verify_checksum(self) -> None:
        raw = b"vm-image-bytes"
        s256 = hashlib.sha256(raw).hexdigest()
        s512 = hashlib.sha512(raw).hexdigest()
        self.assertEqual(images.parse_checksum(f"{s256}\n", "a.img"), s256)
        self.assertEqual(images.parse_checksum(f"{s256} *a.img\n", "a.img"), s256)
        self.assertEqual(
            images.parse_checksum(f"SHA512 (a.img) = {s512.upper()}\n", "a.img"), s512
        )
        self.assertIsNone(images.parse_checksum("garbage\n", "a.img"))
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "a.img"
            path.write_bytes(raw)
            http = _FakeHttp(
                texts={
                    "https://example/SHA256": f"{s256}  a.img\n",
                    "https://example/BAD": f"{'0' * 64}  a.img\n",
                    "https://example/EMPTY": "",
                    "https://example/SHA512": f"SHA512 (a.img) = {s512}\n",
                }
            )
            with redirect_stderr(io.StringIO()):
                self.assertTrue(
                    images.verify_checksum(path, "a.img", "https://example/SHA256", client=http)
                )
                self.assertTrue(
                    images.verify_checksum(
                        path,
                        "a.img",
                        "https://example/EMPTY",
                        "https://example/SHA512",
                        alg="sha512",
                        client=http,
                    )
                )
                self.assertFalse(
                    images.verify_checksum(path, "a.img", "https://example/BAD", client=http)
                )
                self.assertFalse(
                    images.verify_checksum(path, "a.img", "https://example/EMPTY", client=http)
                )

    def test_ensure_image_dry_run_fs_only_for_freebsd(self) -> None:
        http = _FakeHttp(
            texts={
                "https://deb.debian.org/debian/dists/stable/Release": "Codename: trixie\n",
                "https://cloud.debian.org/images/cloud/trixie/latest/": "debian-13-generic-amd64.qcow2",
                "https://download.freebsd.org/releases/VM-IMAGES/": 'href="15.0-RELEASE/"',
            },
            heads={
                "https://cloud.debian.org/images/cloud/trixie/latest/debian-13-generic-amd64.qcow2": True,
                "https://download.freebsd.org/releases/VM-IMAGES/15.0-RELEASE/amd64/Latest/FreeBSD-15.0-RELEASE-amd64-BASIC-CLOUDINIT-zfs.raw.xz": True,
            },
        )
        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.dict(os.environ, {"SETUP_CPU_ARCH_OVERRIDE": "x86_64"}):
                out_lx = io.StringIO()
                with redirect_stdout(out_lx):
                    images.ensure_image("lx", dest_dir=tmp, fmt="qcow2", dry_run=True, client=http)
                self.assertNotIn("fs=", out_lx.getvalue())
                out_fb = io.StringIO()
                with redirect_stdout(out_fb):
                    images.ensure_image(
                        "fb", dest_dir=tmp, fmt="raw", fs="zfs", dry_run=True, client=http
                    )
                self.assertIn("fs=zfs", out_fb.getvalue())

    def test_ensure_image_download_and_decompress(self) -> None:
        raw_gz = b"netbsd-disk-image"
        gz_bytes = gzip.compress(raw_gz)
        gz_sha = hashlib.sha512(gz_bytes).hexdigest()
        raw_xz = b"freebsd-disk-image"
        xz_bytes = lzma.compress(raw_xz)
        xz_sha = hashlib.sha256(xz_bytes).hexdigest()
        http = _FakeHttp(
            texts={
                "https://cdn.netbsd.org/pub/NetBSD/images/": "10.1/",
                "https://cdn.netbsd.org/pub/NetBSD/images/10.1/SHA512": (
                    f"SHA512 (NetBSD-10.1-amd64-live.img.gz) = {gz_sha}\n"
                ),
                "https://download.freebsd.org/releases/VM-IMAGES/": 'href="15.0-RELEASE/"',
                "https://download.freebsd.org/releases/VM-IMAGES/15.0-RELEASE/amd64/Latest/CHECKSUM.SHA256": (
                    f"SHA256 (FreeBSD-15.0-RELEASE-amd64-BASIC-CLOUDINIT-ufs.raw.xz) = {xz_sha}\n"
                ),
            },
            payloads={
                "https://cdn.netbsd.org/pub/NetBSD/images/10.1/NetBSD-10.1-amd64-live.img.gz": gz_bytes,
                "https://download.freebsd.org/releases/VM-IMAGES/15.0-RELEASE/amd64/Latest/FreeBSD-15.0-RELEASE-amd64-BASIC-CLOUDINIT-ufs.raw.xz": xz_bytes,
            },
        )
        with tempfile.TemporaryDirectory() as tmp:
            with \
                mock.patch.dict(os.environ, {"SETUP_CPU_ARCH_OVERRIDE": "x86_64"}), \
                mock.patch.object(images.shutil, "which", return_value=None), \
                redirect_stderr(io.StringIO()):
                nb_path = images.ensure_image("nb", dest_dir=tmp, client=http)
                fb_path = images.ensure_image("fb", dest_dir=tmp, fmt="raw", client=http)
            assert nb_path is not None and fb_path is not None
            self.assertEqual(Path(nb_path).read_bytes(), raw_gz)
            self.assertEqual(Path(fb_path).read_bytes(), raw_xz)
            self.assertFalse(Path(f"{nb_path}.gz").exists())
            self.assertFalse(Path(f"{fb_path}.xz").exists())

    def test_resolve_windows_and_virtio_isos(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fake_iso = Path(tmp) / "win.iso"
            fake_iso.write_bytes(b"iso")
            http = _FakeHttp(
                heads={images._DEFAULT_VIRTIO_URL: True},
                payloads={images._DEFAULT_VIRTIO_URL: b"virtio"},
            )
            with \
                mock.patch.dict(os.environ, {"VM_IMAGE_CACHE": tmp}), \
                redirect_stderr(io.StringIO()):
                self.assertEqual(
                    images.resolve_windows_iso(str(fake_iso), dry_run=False, client=http),
                    str(fake_iso),
                )
                self.assertIsNone(
                    images.resolve_windows_iso(str(fake_iso) + ".missing", False, http)
                )
                dry_virt = images.resolve_virtio_win_iso(dry_run=True, client=http)
                self.assertEqual(dry_virt, str(Path(tmp) / "virtio-win.iso"))
                dl_virt = images.resolve_virtio_win_iso(dry_run=False, client=http)
                assert dl_virt is not None
                self.assertEqual(Path(dl_virt).read_bytes(), b"virtio")


class CidataTests(unittest.TestCase):
    def test_render_nocloud_templates(self) -> None:
        meta = cidata.render_meta_data("debian", timestamp=12345)
        self.assertEqual(meta, "instance-id: debian-12345\nlocal-hostname: debian\n")
        for guest, needle in (("lx", "uid: '1001'"), ("fb", "sysrc sshd_enable=YES"), ("ix", "ipadm create-if")):
            ud = cidata.render_user_data(guest, "vm1", "usr", "ssh-ed25519 KEY", "192.168.8.2", "192.168.8.1", "52:54:00:00:00:01")
            self.assertTrue(ud.startswith(cidata._CLOUD_HEADER + "\n"))
            self.assertIn(needle, ud)
        self.assertIsNone(cidata.render_network_config("lx", "", "192.168.8.1"))
        net_fb = cidata.render_network_config("fb", "192.168.8.3", "192.168.8.1")
        net_ix = cidata.render_network_config("ix", "192.168.8.6", "192.168.8.1")
        net_lx_mac = cidata.render_network_config("lx", "192.168.8.2", "192.168.8.1", "52:54:00:aa:bb:cc")
        net_lx_nomac = cidata.render_network_config("lx", "192.168.8.2", "192.168.8.1")
        assert net_fb and net_ix and net_lx_mac and net_lx_nomac
        self.assertIn('name: "vtnet0"', net_fb)
        self.assertIn('name: "vioif0"', net_ix)
        self.assertIn('macaddress: "52:54:00:aa:bb:cc"', net_lx_mac)
        self.assertIn('name: "e*"', net_lx_nomac)

    def test_render_user_data_server_and_native_elevation(self) -> None:
        lx_std = cidata.render_user_data("lx", "vm1", "debian", "ssh-ed25519 KEY")
        self.assertIn("sudo: ALL=(ALL) NOPASSWD:ALL", lx_std)
        self.assertIn("opendoas", lx_std)
        self.assertIn("permit nopass debian as root", lx_std)
        self.assertIn("disable_root: false", lx_std)
        self.assertIn("/root/.ssh/authorized_keys", lx_std)
        self.assertIn("PermitRootLogin prohibit-password", lx_std)
        lx_srv = cidata.render_user_data(
            "lx", "vm1", "debian", "ssh-ed25519 KEY", server=True
        )
        self.assertIn("sudo: ALL=(ALL) ALL", lx_srv)
        self.assertIn("permit persist debian as root", lx_srv)
        self.assertNotIn("NOPASSWD", lx_srv)
        self.assertNotIn("permit nopass", lx_srv)

        alp_std = cidata.render_user_data(
            "lx", "alpine", "alpine", "ssh-ed25519 KEY", "192.168.8.10", "192.168.8.1", distro="alpine"
        )
        self.assertIn("shell: /bin/sh", alp_std)
        self.assertIn("groups: wheel", alp_std)
        self.assertNotIn("/bin/bash", alp_std)
        self.assertNotIn("systemctl", alp_std)
        self.assertIn("apk add --no-cache doas sudo", alp_std)
        self.assertIn("permit nopass alpine as root", alp_std)
        self.assertIn("alpine ALL=(ALL:ALL) NOPASSWD: ALL", alp_std)
        self.assertIn("rc-service sshd restart", alp_std)
        alp_srv = cidata.render_user_data(
            "lx", "alpine", "alpine", "ssh-ed25519 KEY", server=True, distro="alpine"
        )
        self.assertIn("permit persist alpine as root", alp_srv)
        self.assertIn("alpine ALL=(ALL:ALL) ALL", alp_srv)
        self.assertNotIn("NOPASSWD", alp_srv)
        self.assertNotIn("permit nopass", alp_srv)

        fb_std = cidata.render_user_data("fb", "vm1", "freebsd", "ssh-ed25519 KEY")
        self.assertNotIn("sudo:", fb_std)
        self.assertIn("pkg install -y doas", fb_std)
        self.assertIn("pkg install -y sudo", fb_std)
        self.assertNotIn("security/sudo", fb_std)
        self.assertNotIn("security/doas", fb_std)
        self.assertIn("permit nopass freebsd as root", fb_std)
        self.assertIn("freebsd ALL=(ALL:ALL) NOPASSWD: ALL", fb_std)
        fb_srv = cidata.render_user_data(
            "fb", "vm1", "freebsd", "ssh-ed25519 KEY", server=True
        )
        self.assertIn("permit persist freebsd as root", fb_srv)
        self.assertIn("freebsd ALL=(ALL:ALL) ALL", fb_srv)
        self.assertNotIn("permit nopass", fb_srv)
        self.assertNotIn("NOPASSWD", fb_srv)

        ix_std = cidata.render_user_data("ix", "vm1", "omnios", "ssh-ed25519 KEY")
        self.assertNotIn("sudo:", ix_std)
        self.assertIn("Primary Administrator", ix_std)
        ix_srv = cidata.render_user_data(
            "ix", "vm1", "omnios", "ssh-ed25519 KEY", server=True
        )
        self.assertNotIn("Primary Administrator", ix_srv)

    def test_profile_is_server_and_cli_cidata_server(self) -> None:
        prof = ProvisionProfile()
        self.assertFalse(prof.is_server())
        prof.apply_setup("server")
        self.assertTrue(prof.is_server())
        prof.reset()
        prof.apply_with("shell,setup:server")
        self.assertTrue(prof.is_server())
        with mock.patch.object(cidata, "build_cidata_iso", return_value=True) as spy:
            rc = cli.main(["cidata", "lx", "vm1", "debian", "", "", "/tmp/c.iso", "", "1"])
            self.assertEqual(rc, 0)
            self.assertTrue(spy.call_args.kwargs["server"])
            spy.reset_mock()
            with mock.patch.dict(os.environ, {"VM_SERVER": "1"}, clear=False):
                rc = cli.main(["cidata", "fb", "vm2", "freebsd", "", "", "/tmp/c.iso"])
            self.assertEqual(rc, 0)
            self.assertTrue(spy.call_args.kwargs["server"])
            spy.reset_mock()
            with mock.patch.dict(
                os.environ, {"VM_SERVER": "0", "VM_NOPASS": "1"}, clear=False
            ):
                rc = cli.main(["cidata", "lx", "vm3", "debian", "", "", "/tmp/c.iso"])
            self.assertEqual(rc, 0)
            self.assertFalse(spy.call_args.kwargs["server"])
            spy.reset_mock()
            rc = cli.main(["cidata", "lx", "alp", "alpine", "", "", "/tmp/c.iso", "", "0", "alpine"])
            self.assertEqual(rc, 0)
            self.assertEqual(spy.call_args.kwargs["distro"], "alpine")
            spy.reset_mock()
            with mock.patch.dict(os.environ, {"VM_DISTRO": "alpine"}, clear=False):
                rc = cli.main(["cidata", "lx", "alp", "alpine", "", "", "/tmp/c.iso"])
            self.assertEqual(rc, 0)
            self.assertEqual(spy.call_args.kwargs["distro"], "alpine")

    def test_render_windows_escaping(self) -> None:
        xml_text = cidata.render_autounattend_xml("win<1>&2", "u&<r>")
        root = ET.fromstring(xml_text)
        texts = [el.text for el in root.iter() if el.text]
        self.assertIn("win<1>&2", texts)
        self.assertIn("u&<r>", texts)
        ps1 = cidata.render_setup_ssh_ps1("192.168.8.7", "192.168.8.1", "ssh-ed25519 A o'brien")
        self.assertIn("o''brien", ps1)


class CreateTests(unittest.TestCase):
    def test_parse_args_and_rocky_defaults(self) -> None:
        with mock.patch.dict(os.environ, {"SHELL_VIRT_ENV_OVERRIDE": "bare-metal"}):
            opts = create.parse_args(["lx", "--distro", "rocky", "--shell", "--no-profile", "--no-setup", "--dry-run"])
            assert opts is not None
            self.assertEqual(opts.vm_name, "rocky")
            self.assertEqual(opts.vm_user, "rocky")
            self.assertEqual(opts.profile.shell, 1)
            self.assertEqual(opts.profile.profile, 0)
            self.assertTrue(opts.dry_run)
            named = create.parse_args(["lx", "--distro=rocky", "--name=rk1", "--user=ops"])
            assert named is not None
            self.assertEqual(named.vm_name, "rk1")
            self.assertEqual(named.vm_user, "ops")
            alp = create.parse_args(["lx", "--distro", "Alpine", "--none"])
            assert alp is not None
            self.assertEqual(alp.distro, "alpine")
            self.assertEqual(alp.vm_name, "alpine")
            self.assertEqual(alp.vm_user, "alpine")
            with redirect_stderr(io.StringIO()):
                self.assertIsNone(create.parse_args(["lx", "--distro", "nonexistent-distro"]))
            hlp = create.parse_args(["lx", "--help"])
            assert hlp is not None
            self.assertTrue(hlp.show_help)

    def test_guards_and_dry_run_output(self) -> None:
        http = _FakeHttp(
            texts={
                "https://deb.debian.org/debian/dists/stable/Release": "Codename: trixie\n",
                "https://cloud.debian.org/images/cloud/trixie/latest/": "debian-13-generic-amd64.qcow2",
                "https://download.freebsd.org/releases/VM-IMAGES/": 'href="15.0-RELEASE/"',
                "https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/cloud/": (
                    'href="alpine-3.25.1-x86_64-cloudinit-r0.qcow2" '
                    'href="alpine-3.25.1-x86_64-cloudinit-r0.vhd"'
                ),
            },
            heads={
                images._DEFAULT_VIRTIO_URL: True,
                "https://cloud.debian.org/images/cloud/trixie/latest/debian-13-generic-amd64.qcow2": True,
                "https://download.freebsd.org/releases/VM-IMAGES/15.0-RELEASE/amd64/Latest/FreeBSD-15.0-RELEASE-amd64-BASIC-CLOUDINIT-zfs.raw.xz": True,
                "https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/cloud/alpine-3.25.1-x86_64-cloudinit-r0.qcow2": True,
                "https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/cloud/alpine-3.25.1-x86_64-cloudinit-r0.vhd": True,
            },
        )
        with tempfile.TemporaryDirectory() as tmp:
            base_env = {
                "SHELL_VIRT_ENV_OVERRIDE": "bare-metal",
                "DETECTED_OS": "linux",
                "SETUP_CPU_ARCH_OVERRIDE": "x86_64",
                "XDG_STATE_HOME": tmp,
                "VM_IMAGE_CACHE": tmp,
            }
            with mock.patch.dict(os.environ, {**base_env, "SHELL_VIRT_ENV_OVERRIDE": "container"}):
                with redirect_stderr(io.StringIO()):
                    self.assertEqual(create.run_cli(["lx", "--dry-run"], client=http), 1)
            with mock.patch.dict(os.environ, {**base_env, "DETECTED_OS": "openbsd"}):
                with redirect_stderr(io.StringIO()):
                    self.assertEqual(create.run_cli(["lx", "--gui", "--dry-run"], client=http), 1)
            with mock.patch.dict(os.environ, base_env):
                with redirect_stderr(io.StringIO()):
                    self.assertEqual(create.run_cli(["mx", "--dry-run"], client=http), 1)
                out_lx = io.StringIO()
                with redirect_stdout(out_lx):
                    rc = create.run_cli(["lx", "--dry-run"], client=http)
                self.assertEqual(rc, 0)
                self.assertNotIn("fs=", out_lx.getvalue())
                out_wn, err_wn = io.StringIO(), io.StringIO()
                with redirect_stdout(out_wn), redirect_stderr(err_wn):
                    rc = create.run_cli(["wn", "--iso", "/tmp/win.iso", "--dry-run"], client=http)
                self.assertEqual(rc, 0)
                self.assertIn("4G", out_wn.getvalue())
                self.assertIn("40G", out_wn.getvalue())
            with mock.patch.dict(os.environ, {**base_env, "DETECTED_OS": "macos"}):
                out_mx = io.StringIO()
                with redirect_stdout(out_mx):
                    rc = create.run_cli(["mx", "--dry-run"], client=http)
                self.assertEqual(rc, 0)
                self.assertIn("4 vCPU", out_mx.getvalue())
            with mock.patch.dict(os.environ, {**base_env, "DETECTED_OS": "freebsd"}):
                out_fb = io.StringIO()
                with redirect_stdout(out_fb):
                    rc = create.run_cli(["fb", "--fs", "zfs", "--dry-run"], client=http)
                self.assertEqual(rc, 0)
                self.assertIn("fs=zfs", out_fb.getvalue())
            with mock.patch.dict(os.environ, {**base_env, "DETECTED_OS": "windows"}), mock.patch.object(defaults, "find_qemu_img", return_value=None):
                out_win_alp = io.StringIO()
                with redirect_stdout(out_win_alp):
                    rc = create.run_cli(["lx", "--distro", "alpine", "--dry-run"], client=http)
                self.assertEqual(rc, 0)
                self.assertIn("alpine-3.25.1-x86_64-cloudinit-r0.vhd", out_win_alp.getvalue())

    def test_cli_help_and_unknown_command(self) -> None:
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out):
            self.assertEqual(cli.main(["create", "--help"]), 0)
        self.assertIn("vm-create.sh", out.getvalue())
        with redirect_stderr(err):
            self.assertEqual(cli.main(["nope"]), 1)

    def test_shell_wrappers_profile_and_state_integration(self) -> None:
        setup_root = _vm_dir.parents[1]
        with tempfile.TemporaryDirectory() as tmp:
            script = (
                'set -eu\n'
                f'_sd="{setup_root}"\n'
                f'_setup_root="{setup_root}"\n'
                '. "${_setup_root}/core/ui.sh"\n'
                '. "${_setup_root}/common/vm/common.sh"\n'
                '. "${_sd}/common/vm/profile.sh"\n'
                '_prov_reset\n'
                '_prov_consume_flag --setup=server\n'
                'printf "P=%s|S=%s\\n" "${_prov_setup_run}" "${_prov_shift}"\n'
                '_vm_state_save demo lx gabriel 192.168.8.42 2222 linux rocky\n'
                'printf "IP=%s\\n" "$(_vm_state_read demo VM_IP)"\n'
                'printf "DISTRO=%s\\n" "$(_vm_state_read demo VM_DISTRO)"\n'
                '_vm_state_delete demo\n'
                'printf "AFTER=%s\\n" "$(_vm_state_read demo VM_IP)"\n'
                'printf "BOOT_DEB=%s\\n" "$(_vm_kvm_boot_arg lx debian)"\n'
                'printf "BOOT_ALP=%s\\n" "$(VM_DISTRO=alpine _vm_kvm_boot_arg lx)"\n'
            )
            env = os.environ.copy()
            env["XDG_STATE_HOME"] = tmp
            env["PYTHONDONTWRITEBYTECODE"] = "1"
            proc = subprocess.run(
                ["sh", "-c", script],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(
                proc.stdout.splitlines(),
                [
                    "P=server|S=1",
                    "IP=192.168.8.42",
                    "DISTRO=rocky",
                    "AFTER=",
                    "BOOT_DEB=uefi",
                    "BOOT_ALP=firmware=efi,firmware.feature0.name=secure-boot,firmware.feature0.enabled=no",
                ],
            )


    def test_kvm_os_variant_and_ob_wait_failfast(self) -> None:
        vm_dir = Path(__file__).resolve().parent
        with tempfile.TemporaryDirectory() as td:
            bin_dir = Path(td) / "bin"
            bin_dir.mkdir()
            osinfo = bin_dir / "osinfo-query"
            osinfo.write_text("#!/bin/sh\nprintf 'openbsd7.9\nopenbsd8.0\nfreebsd15.0\n'\n", encoding="utf-8")
            osinfo.chmod(0o755)
            pxe = Path(td) / "pxe"
            pxe.mkdir()
            (pxe / "http.log").write_text("bind failed\n", encoding="utf-8")
            posix_bin = bin_dir.as_posix()
            if os.name == "nt" and len(posix_bin) >= 2 and posix_bin[1] == ":":
                posix_bin = f"/{posix_bin[0].lower()}{posix_bin[2:]}"
            script = (
                f'set -eu; _setup_root="{vm_dir.parent.parent.as_posix()}"; '
                f'. "${{_setup_root}}/core/ui.sh"; '
                f'. "{vm_dir.as_posix()}/common.sh"; '
                f'. "{vm_dir.as_posix()}/openbsd-autoinstall.sh"; '
                f'PATH="{posix_bin}:/usr/bin:$PATH"; '
                f'printf "OB=%s\n" "$(_vm_kvm_os_variant ob)"; '
                f'printf "FB=%s\n" "$(_vm_kvm_os_variant fb)"; '
                f'printf "IX=%s\n" "$(_vm_kvm_os_variant ix)"; '
                f'_vm_virsh() {{ case "$1" in domifaddr) return 0 ;; domstate) echo "shut off" ;; esac; }}; '
                f'if _ob_kvm_wait_install "test-ob" "{pxe}" 4 2>/dev/null; then echo "WAIT=unexpected"; else echo "WAIT=failfast"; fi'
            )
            env = os.environ.copy()
            env["PYTHONDONTWRITEBYTECODE"] = "1"
            proc = subprocess.run(
                ["sh", "-c", script],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            lines = proc.stdout.splitlines()
            self.assertIn("OB=openbsd8.0", lines)
            self.assertIn("FB=freebsd15.0", lines)
            self.assertIn("IX=generic", lines)
            self.assertIn("WAIT=failfast", lines)
            self.assertTrue(any("virsh console test-ob" in line for line in lines), lines)
            kvm_src = (vm_dir / "backend-kvm.sh").read_text(encoding="utf-8")
            self.assertIn('elif [ "${_guest_id}" = "lx" ] || [ "${_guest_id}" = "fb" ]; then', kvm_src)
            self.assertNotIn('--os-variant generic', kvm_src)
            bhyve_src = (vm_dir / "backend-bhyve.sh").read_text(encoding="utf-8")
            self.assertIn('[ "${_guest_id}" != "wn" ]', bhyve_src)
            qemu_src = (vm_dir / "backend-qemu.sh").read_text(encoding="utf-8")
            self.assertIn("_ui_err \"QEMU '${_vm_name}' parou durante ensure.\"", qemu_src)



class WindowsHyperVCompatTests(unittest.TestCase):
    def test_find_ssh_pubkey_falls_back_to_userprofile(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            home_dir = Path(td) / "msys_home"
            win_profile = Path(td) / "win_profile"
            home_dir.mkdir()
            (win_profile / ".ssh").mkdir(parents=True)
            key_line = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKey gabri@win11"
            (win_profile / ".ssh" / "id_ed25519.pub").write_text(
                key_line + "\n", encoding="utf-8"
            )
            with (
                mock.patch.object(Path, "home", return_value=home_dir),
                mock.patch.dict(
                    os.environ,
                    {"USERPROFILE": str(win_profile), "VM_SSH_PUBKEY": ""},
                    clear=False,
                ),
            ):
                self.assertEqual(defaults.find_ssh_pubkey(), key_line)

    def test_pack_iso_invokes_windows_imapi_when_unix_tools_missing(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_iso = Path(td) / "cidata.iso"
            with (
                mock.patch.dict(os.environ, {"DETECTED_OS": "windows"}, clear=False),
                mock.patch.object(cidata.shutil, "which", return_value=None),
                mock.patch.object(cidata, "_pack_iso_windows_imapi", return_value=True) as imapi,
                mock.patch.object(cidata, "pack_iso_rockridge", return_value=True) as rr,
            ):
                self.assertTrue(cidata.pack_iso(td, out_iso, "cidata"))
                rr.assert_called_once_with(td, str(out_iso), "cidata")
                self.assertTrue(cidata.pack_iso(td, out_iso, "UNATTEND"))
                imapi.assert_called_once_with(td, str(out_iso), "UNATTEND")


class WindowsQemuFlowTests(unittest.TestCase):
    def test_parse_args_accepts_tcg_flag(self) -> None:
        opts = create.parse_args(["ob", "--tcg", "--dry-run"])
        self.assertIsNotNone(opts)
        assert opts is not None
        self.assertEqual(opts.guest_id, "ob")
        self.assertTrue(opts.allow_tcg)
        self.assertTrue(opts.dry_run)

    def test_find_qemu_img_windows_fallback(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            qdir = Path(td) / "qemu"
            qdir.mkdir(parents=True)
            qimg = qdir / "qemu-img.exe"
            qimg.write_text("", encoding="utf-8")
            with (
                mock.patch.object(defaults, "host_os", return_value="windows"),
                mock.patch.object(defaults.shutil, "which", return_value=None),
                mock.patch.dict(os.environ, {"ProgramFiles": td}, clear=False),
            ):
                self.assertEqual(defaults.find_qemu_img(), str(qimg))

    def test_backend_qemu_whpx_and_windows_contracts(self) -> None:
        qemu_src = (_vm_dir / "backend-qemu.sh").read_text(encoding="utf-8")
        create_src = (_vm_dir / "qemu-create.sh").read_text(encoding="utf-8")
        combined_qemu_src = qemu_src + "\n" + create_src
        self.assertIn("_resolve_qemu_tool", qemu_src)
        launch_src = (_vm_dir / "qemu-launch.sh").read_text(encoding="utf-8")
        self.assertTrue("whpx" in qemu_src or "whpx" in launch_src)
        self.assertIn('VM_ALLOW_TCG:-}" = "0"', qemu_src)
        self.assertIn('_pxe_dir="$(_vm_mktemp_dir)"', combined_qemu_src)
        self.assertIn('$(_qemu_img_bin)', combined_qemu_src)
        self.assertNotIn('-serial "unix:${_vm_dir}/console.sock,server=on,wait=off" -pidfile "${_vm_dir}/qemu.pid" -daemonize', combined_qemu_src)

        common_src = (_vm_dir / "common.sh").read_text(encoding="utf-8")
        self.assertIn("_vm_mktemp_dir()", common_src)
        ssh_src = (_vm_dir / "ssh-helpers.sh").read_text(encoding="utf-8")
        self.assertIn("_qemu_ssh_bin", ssh_src)
        self.assertIn("_qemu_ssh_key_path", ssh_src)

    def test_qemu_helpers_sh_resolution_and_mktemp_with_spaces(self) -> None:
        sh_bin = defaults.shutil.which("sh")
        if not sh_bin:
            self.skipTest("POSIX sh unavailable")
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            fake_bin = base / "Program Files" / "qemu"
            fake_bin.mkdir(parents=True)
            fake_q = fake_bin / "qemu-system-x86_64.exe"
            fake_i = fake_bin / "qemu-img.exe"
            fake_q.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            fake_i.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            if os.name != "nt":
                fake_q.chmod(0o755)
                fake_i.chmod(0o755)
            temp_spaces = base / "Temp With Spaces"
            temp_spaces.mkdir()
            setup_root = _vm_dir.parent.parent
            script = (
                f'_os="windows"; '
                f'_setup_root="{setup_root.as_posix()}"; '
                f'ProgramFiles="{(base / "Program Files").as_posix()}"; '
                f'command() {{ '
                f'  if [ "${{1:-}}" = "-v" ]; then '
                f'    case "${{2:-}}" in '
                f'      qemu-system-x86_64|qemu-img) return 1 ;; '
                f'    esac; '
                f'  fi; '
                f'  builtin command "$@"; '
                f'}}; '
                f'. "{setup_root.as_posix()}/core/ui.sh"; '
                f'. "{_vm_dir.as_posix()}/common.sh"; '
                f'. "{_vm_dir.as_posix()}/qemu-helpers.sh"; '
                f'printf "QEMU=%s\\n" "$(_resolve_qemu_tool qemu-system-x86_64)"; '
                f'printf "QIMG=%s\\n" "$(_qemu_img_bin)"; '
                f'd="$(TMPDIR="" TEMP="{temp_spaces.as_posix()}" _vm_mktemp_dir)"; '
                f'printf "MKTEMP_EXISTS=%s\\n" "$([ -d "$d" ] && echo yes || echo no)"; '
                f'rm -rf "$d"'
            )
            proc = subprocess.run(
                [sh_bin, "-c", script],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("MKTEMP_EXISTS=yes", proc.stdout)
            self.assertIn("qemu-system-x86_64.exe", proc.stdout)
            self.assertIn("qemu-img.exe", proc.stdout)


class ArchArtixTests(unittest.TestCase):
    def test_resolve_arch_and_artix_images(self) -> None:
        http = _FakeHttp(
            texts={
                "https://geo.mirror.pkgbuild.com/images/latest/": (
                    'href="Arch-Linux-x86_64-cloudimg-20261201.1.qcow2" '
                    'href="Arch-Linux-x86_64-cloudimg-20261215.640028.qcow2"'
                ),
                "https://iso.artixlinux.org/iso/": (
                    'href="https://mirror3.artixlinux.org/iso/artix-base-openrc-20261102-x86_64.iso"'
                ),
            }
        )
        arch = images.resolve_vm_image("lx", "amd64", "qcow2", distro="arch", client=http)
        self.assertIsNotNone(arch)
        assert arch is not None
        self.assertEqual(arch.img_name, "Arch-Linux-x86_64-cloudimg-20261215.640028.qcow2")
        self.assertTrue(arch.chk_url.endswith(".SHA256"))
        self.assertEqual(arch.alg, "sha256")

        artix = images.resolve_vm_image("lx", "amd64", "qcow2", distro="artix", client=http)
        self.assertIsNotNone(artix)
        assert artix is not None
        self.assertEqual(artix.img_name, "artix-base-openrc-20261102-x86_64.iso")
        self.assertEqual(artix.chk_url, "https://iso.artixlinux.org/iso/sha256sums")
        self.assertEqual(artix.alg, "sha256")

        err = io.StringIO()
        with redirect_stderr(err):
            self.assertIsNone(images.resolve_vm_image("lx", "arm64", "qcow2", distro="arch", client=http))
            self.assertIsNone(images.resolve_vm_image("lx", "arm64", "qcow2", distro="artix", client=http))

    def test_cidata_arch_systemd_vs_artix_openrc(self) -> None:
        arch_ud = cidata.render_user_data("lx", "arch", "arch", "ssh-ed25519 AAAA", "192.168.8.2", "192.168.8.1", distro="arch")
        self.assertIn("systemctl", arch_ud)
        self.assertIn("pacman", arch_ud)
        self.assertIn("hyperv", arch_ud)

        artix_ud = cidata.render_user_data("lx", "artix", "artix", "ssh-ed25519 AAAA", "192.168.8.2", "192.168.8.1", distro="artix")
        self.assertIn("rc-update add sshd default", artix_ud)
        self.assertIn("rc-service sshd restart", artix_ud)
        self.assertIn("pacman -Sy --noconfirm opendoas sudo", artix_ud)
        self.assertIn("hyperv-openrc", artix_ud)
        self.assertNotIn("systemctl", artix_ud)

    def test_create_parse_arch_and_artix(self) -> None:
        opts_arch = create.parse_args(["lx", "--distro", "arch"])
        self.assertIsNotNone(opts_arch)
        assert opts_arch is not None
        self.assertEqual(opts_arch.vm_name, "arch")
        self.assertEqual(opts_arch.vm_user, "arch")

        opts_artix = create.parse_args(["lx", "--distro", "artix"])
        self.assertIsNotNone(opts_artix)
        assert opts_artix is not None
        self.assertEqual(opts_artix.vm_name, "artix")
        self.assertEqual(opts_artix.vm_user, "artix")


if __name__ == "__main__":
    unittest.main()
