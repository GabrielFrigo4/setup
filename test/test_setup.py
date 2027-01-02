"""Unit tests for Setup (common/iso Python engine & FreeBSD flua contracts)."""

from __future__ import annotations

import hashlib
import lzma
import sys
import tempfile
import unittest
from pathlib import Path

SETUP_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(SETUP_ROOT / "common/iso"))

from _iso import SYSTEMS, catalog, cli


class SetupOnda9BTests(unittest.TestCase):
    """Verify ISO resolution, verification, XZ extraction, and flua invariants."""

    def test_iso_catalog_resolvers(self) -> None:
        """Dynamic mirror parsers select the highest valid ISO release."""
        pages = {
            "https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/": '<a href="debian-13.2.0-amd64-netinst.iso">iso</a>',
            "https://download.freebsd.org/releases/amd64/amd64/": '<a href="14.3-RELEASE/">14.3</a><a href="15.2-RELEASE/">15.2</a>',
            "https://cdn.openbsd.org/pub/OpenBSD/": '<a href="7.7/">7.7</a><a href="7.8/">7.8</a>',
            "https://cdn.openbsd.org/pub/OpenBSD/7.8/amd64/": '<a href="install78.iso">iso</a>',
            "http://deb.devuan.org/merged/dists/stable/Release": "Origin: Devuan\nCodename: excalibur\n",
            "https://files.devuan.org/devuan_excalibur/installer-iso/": '<a href="devuan_excalibur_6.0.0_amd64_netinstall.iso">iso</a>',
            "https://iso.artixlinux.org/iso/": '<a href="https://mirror3.artixlinux.org/iso/artix-base-openrc-20261102-x86_64.iso">iso</a>',
        }
        deb = catalog.resolve_iso("debian", fetcher=pages.__getitem__)
        self.assertEqual(deb.filename, "debian-13.2.0-amd64-netinst.iso")
        self.assertEqual(deb.checksum_mode, "col1")

        fbsd = catalog.resolve_iso("freebsd", fetcher=pages.__getitem__)
        self.assertEqual(fbsd.filename, "FreeBSD-15.2-RELEASE-amd64-disc1.iso.xz")
        self.assertIn("15.2", fbsd.checksum_url)

        obsd = catalog.resolve_iso("openbsd", fetcher=pages.__getitem__)
        self.assertEqual(obsd.filename, "install78.iso")

        dev = catalog.resolve_iso("devuan", fetcher=pages.__getitem__)
        self.assertEqual(dev.filename, "devuan_excalibur_6.0.0_amd64_netinstall.iso")

        artix = catalog.resolve_iso("artix", fetcher=pages.__getitem__)
        self.assertEqual(artix.filename, "artix-base-openrc-20261102-x86_64.iso")
        self.assertEqual(artix.checksum_url, "https://iso.artixlinux.org/iso/sha256sums")
        self.assertEqual(len(SYSTEMS), 11)

    def test_checksum_parser_and_hash_verify(self) -> None:
        """Both BSD and GNU col1 checksum formats validate cleanly via hashlib."""
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "test.iso"
            p.write_bytes(b"universal-setup-iso-payload")
            digest = hashlib.sha256(b"universal-setup-iso-payload").hexdigest()
            bsd_txt = f"SHA256 (test.iso) = {digest}\n"
            col1_txt = f"{digest}  test.iso\n"
            self.assertEqual(catalog.extract_checksum(bsd_txt, "test.iso", "bsd"), digest)
            self.assertEqual(catalog.extract_checksum(col1_txt, "test.iso", "col1"), digest)
            self.assertTrue(cli.verify_file_hash(p, digest, "sha256"))
            self.assertFalse(cli.verify_file_hash(p, "0" * 64, "sha256"))

    def test_lzma_decompress(self) -> None:
        """Native stdlib lzma decompresses .iso.xz without external unxz."""
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "img.iso.xz"
            dst = Path(tmp) / "img.iso"
            src.write_bytes(lzma.compress(b"freebsd-disc1-bytes"))
            cli.decompress_xz(src, dst)
            self.assertFalse(src.exists())
            self.assertEqual(dst.read_bytes(), b"freebsd-disc1-bytes")

    def test_freebsd_flua_contracts(self) -> None:
        """All 9 FreeBSD flua scripts enforce shebang, size cap, and probe-first."""
        paired = (
            SETUP_ROOT / "freebsd/desktop/system/zfs-arc.lua",
            SETUP_ROOT / "freebsd/desktop/system/ttys.lua",
            SETUP_ROOT / "freebsd/desktop/system/vt-autofont.lua",
            SETUP_ROOT / "freebsd/desktop/gui/ly.lua",
            SETUP_ROOT / "freebsd/desktop/network/net-auto-switch.lua",
            SETUP_ROOT / "freebsd/desktop/network/wifibox.lua",
            SETUP_ROOT / "freebsd/container/bhyve.lua",
            SETUP_ROOT / "freebsd/container/jails.lua",
        )
        inspect_lua = SETUP_ROOT / "freebsd/container/bastille-inspect.lua"

        for lua_path in (*paired, inspect_lua):
            text = lua_path.read_text(encoding="utf-8")
            lines = text.splitlines()
            self.assertEqual(lines[0], "#!/usr/libexec/flua", f"Bad shebang in {lua_path.name}")
            self.assertLessEqual(len(lines), 256, f"Monolith cap exceeded in {lua_path.name}")
            self.assertIn("pcall(require", text)
            self.assertIn('rawget(_G, "arg")', text)

        for lua_path in paired:
            sh_wrapper = lua_path.with_suffix(".sh")
            self.assertTrue(sh_wrapper.is_file())
            self.assertIn("/usr/libexec/flua", sh_wrapper.read_text(encoding="utf-8"))

        vt_sh = (SETUP_ROOT / "freebsd/desktop/system/vt-autofont.sh").read_text(encoding="utf-8")
        self.assertIn(". /etc/rc.subr", vt_sh)

        bastille_sh = (SETUP_ROOT / "freebsd/container/bastille.sh").read_text(encoding="utf-8")
        self.assertIn("bastille-inspect.lua", bastille_sh)

        net_iso = (SETUP_ROOT / "freebsd/desktop/network/net-isolation.sh").read_text(encoding="utf-8")
        self.assertIn("net-auto-switch.lua", net_iso)
        self.assertIn("net-auto-switch watch", net_iso)

    def test_oci_cli_recipe_contract(self) -> None:
        """Verify common/cli/oci.sh covers FreeBSD, Fedora, macOS, Windows, and Linux."""
        oci_sh = (SETUP_ROOT / "common/cli/oci.sh").read_text(encoding="utf-8")
        self.assertTrue(oci_sh.startswith("#!/usr/bin/env sh\n"))
        self.assertIn("devel/oci-cli", oci_sh)
        self.assertIn("dnf install --assumeyes oci-cli", oci_sh)
        self.assertIn("brew install oci-cli", oci_sh)
        self.assertIn("Oracle.OCI-CLI", oci_sh)
        self.assertIn("pipx install oci-cli", oci_sh)
        self.assertIn("uv tool install oci-cli", oci_sh)
        winget_json = (SETUP_ROOT / "windows/native/pkg/winget.json").read_text(encoding="utf-8")
        self.assertIn('"Oracle.OCI-CLI"', winget_json)

    def test_typesetting_and_editorial_toolchain_contract(self) -> None:
        """Verify complete TeX Live, PDF, font, and uv provisioning across OSes."""
        ts_sh = (SETUP_ROOT / "common/docs/typesetting.sh").read_text(encoding="utf-8")
        for token in (
            "lua-widow-control.sty",
            "Inter-Regular.otf",
            "circuitikz.sty",
            "algorithm2e.sty",
            "djvutxt",
            "qpdf",
            "mingw-w64-ucrt-x86_64-texlive-luatex",
            "mingw-w64-ucrt-x86_64-texlive-science",
            "mingw-w64-ucrt-x86_64-texlive-fonts-extra",
            "mingw-w64-ucrt-x86_64-texlive-pictures",
            "mingw-w64-ucrt-x86_64-texlive-lang-english",
            "mingw-w64-ucrt-x86_64-qpdf",
            "texlive-fonts-extra",
            "texlive-science",
            "texlive-collection-mathscience",
            "texlive-mathscience",
            "print/qpdf",
        ):
            self.assertIn(token, ts_sh)

        msys_docs = (SETUP_ROOT / "windows/msys2/docs.sh").read_text(encoding="utf-8")
        self.assertTrue(msys_docs.startswith("#!/usr/bin/env sh\n"))
        self.assertIn("common/docs/typesetting.sh", msys_docs)

        py_sh = (SETUP_ROOT / "common/languages/python.sh").read_text(encoding="utf-8")
        self.assertIn("https://astral.sh/uv/install.sh", py_sh)

        fonts_sh = (SETUP_ROOT / "common/fonts/fonts.sh").read_text(encoding="utf-8")
        self.assertIn("rsms/inter", fonts_sh)
        self.assertIn("fonts-dejavu-core", fonts_sh)

        fonts_ps1 = (SETUP_ROOT / "windows/native/fonts/fonts.ps1").read_text(encoding="utf-8")
        self.assertIn("rsms/inter", fonts_ps1)


if __name__ == "__main__":
    unittest.main()
