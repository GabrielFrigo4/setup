# ----------------------------------------------------------------
# Tests: Host ISA Tier Detection & Guest Compatibility Matrix
# ----------------------------------------------------------------
"""Unit tests for common/vm/_vm/_isa.py across x86_64, arm64, and riscv64."""

from __future__ import annotations

import os
import unittest
from unittest import mock

from _vm import _isa

_V2_FLAGS = "sse3 lahf_lm cx16 popcnt sse4_1 sse4_2 ssse3"
_V3_FLAGS = f"{_V2_FLAGS} avx avx2 bmi1 bmi2 f16c fma lzcnt movbe osxsave"
_V4_FLAGS = f"{_V3_FLAGS} avx512f avx512bw avx512cd avx512dq avx512vl"


class IsaCompatTests(unittest.TestCase):
    """Verify ISA ordering, detection overrides, Win32 rules, and check_compat matrix."""

    def test_isa_order_and_floor_separation(self) -> None:
        self.assertEqual(_isa.ISA_ORDER["x86_64"], ("x86-64-v1", "x86-64-v2", "x86-64-v3", "x86-64-v4"))
        self.assertEqual(_isa.ISA_ORDER["arm64"], ("armv8.0-a", "armv8.1-a", "armv8.2-a"))
        self.assertEqual(_isa.ISA_ORDER["riscv64"], ("rva20", "rva22", "rva23"))
        self.assertIn("debian", _isa.TARGET_ISA_FLOOR)
        self.assertIn("devuan", _isa.TARGET_ISA_FLOOR)
        self.assertIn("arch", _isa.TARGET_ISA_FLOOR)
        self.assertIn("artix", _isa.TARGET_ISA_FLOOR)
        self.assertIsNot(_isa.TARGET_ISA_FLOOR["debian"], _isa.TARGET_ISA_FLOOR["devuan"])
        self.assertIsNot(_isa.TARGET_ISA_FLOOR["arch"], _isa.TARGET_ISA_FLOOR["artix"])
        self.assertEqual(_isa.TARGET_ISA_FLOOR["rocky"]["x86_64"], "x86-64-v3")
        self.assertEqual(_isa.TARGET_ISA_FLOOR["rocky"]["riscv64"], "rva20")
        self.assertEqual(_isa.TARGET_ISA_FLOOR["netbsd"]["riscv64"], "rva20")
        self.assertIsNone(_isa.TARGET_ISA_FLOOR["devuan"]["riscv64"])
        self.assertIsNone(_isa.TARGET_ISA_FLOOR["arch"]["riscv64"])
        self.assertIsNone(_isa.TARGET_ISA_FLOOR["artix"]["arm64"])
        self.assertIsNone(_isa.TARGET_ISA_FLOOR["artix"]["riscv64"])
        self.assertEqual(_isa.TARGET_ISA_FLOOR["windows"]["x86_64"], "x86-64-v2")
        self.assertEqual(_isa.TARGET_ISA_FLOOR["windows"]["arm64"], "armv8.1-a")
        self.assertIsNone(_isa.TARGET_ISA_FLOOR["windows"]["riscv64"])
        self.assertIsNone(_isa.TARGET_ISA_FLOOR["omnios"]["arm64"])
        self.assertIsNone(_isa.TARGET_ISA_FLOOR["omnios"]["riscv64"])

    def test_x86_64_tiers_matrix(self) -> None:
        v1 = _isa.HostISA("x86_64", "x86-64-v1", frozenset({"sse2"}), True)
        v2 = _isa.HostISA("x86_64", "x86-64-v2", frozenset(_V2_FLAGS.split()), True)
        v3 = _isa.HostISA("x86_64", "x86-64-v3", frozenset(_V3_FLAGS.split()), True)
        v4 = _isa.HostISA("x86_64", "x86-64-v4", frozenset(_V4_FLAGS.split()), True)

        self.assertTrue(_isa.check_compat("debian", v1)[0])
        self.assertTrue(_isa.check_compat("devuan", v1)[0])
        self.assertTrue(_isa.check_compat("arch", v1)[0])
        self.assertTrue(_isa.check_compat("artix", v1)[0])
        self.assertTrue(_isa.check_compat("omnios", v1)[0])
        self.assertFalse(_isa.check_compat("windows", v1)[0])
        self.assertTrue(_isa.check_compat("windows", v2)[0])
        self.assertFalse(_isa.check_compat("rocky", v2)[0])
        self.assertIn("x86-64-v3", _isa.check_compat("rocky", v2)[1])
        self.assertTrue(_isa.check_compat("rocky", v3)[0])
        self.assertTrue(_isa.check_compat("rocky", v4)[0])

    def test_x86_64_psabi_completeness_and_dot_normalization(self) -> None:
        with mock.patch.dict(
            os.environ,
            {
                "SETUP_CPU_ARCH_OVERRIDE": "x86_64",
                "SETUP_CPU_FLAGS_OVERRIDE": "sse3 lahf_lm cx16 popcnt sse4.1 sse4.2 ssse3",
            },
            clear=False,
        ):
            host = _isa.detect_host_isa()
            self.assertEqual(host.tier, "x86-64-v2")
            self.assertIn("sse4_1", host.flags)
            self.assertIn("sse4_2", host.flags)

        incomplete_v3 = _V3_FLAGS.replace("osxsave", "").strip()
        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "x86_64", "SETUP_CPU_FLAGS_OVERRIDE": incomplete_v3},
            clear=False,
        ):
            self.assertEqual(_isa.detect_host_isa().tier, "x86-64-v2")

        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "x86_64", "SETUP_CPU_FLAGS_OVERRIDE": "avx2 bmi1 bmi2 fma movbe f16c"},
            clear=False,
        ):
            self.assertEqual(_isa.detect_host_isa().tier, "x86-64-v1")

    def test_arm64_and_riscv64_tiers_matrix(self) -> None:
        a80 = _isa.HostISA("arm64", "armv8.0-a", frozenset({"asimd"}), True)
        a81 = _isa.HostISA("arm64", "armv8.1-a", frozenset({"lse", "crc32"}), True)
        a82 = _isa.HostISA("arm64", "armv8.2-a", frozenset({"lse", "crc32", "dcpop"}), True)

        self.assertTrue(_isa.check_compat("debian", a80)[0])
        self.assertTrue(_isa.check_compat("rocky", a80)[0])
        self.assertFalse(_isa.check_compat("windows", a80)[0])
        self.assertIn("armv8.1-a", _isa.check_compat("windows", a80)[1])
        self.assertTrue(_isa.check_compat("windows", a81)[0])
        self.assertTrue(_isa.check_compat("windows", a82)[0])
        self.assertFalse(_isa.check_compat("omnios", a82)[0])
        self.assertIn("arm64", _isa.check_compat("omnios", a82)[1])

        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "arm64", "SETUP_CPU_FLAGS_OVERRIDE": "fp16"},
            clear=False,
        ):
            self.assertEqual(_isa.detect_host_isa().tier, "armv8.0-a")

        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "arm64", "SETUP_CPU_FLAGS_OVERRIDE": "lse crc32 fp16"},
            clear=False,
        ):
            self.assertEqual(_isa.detect_host_isa().tier, "armv8.1-a")

        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "arm64", "SETUP_CPU_FLAGS_OVERRIDE": "lse crc32 dpb"},
            clear=False,
        ):
            self.assertEqual(_isa.detect_host_isa().tier, "armv8.2-a")

        r20 = _isa.HostISA("riscv64", "rva20", frozenset({"imafdc"}), True)
        r23 = _isa.HostISA("riscv64", "rva23", frozenset({"rvv"}), True)
        self.assertTrue(_isa.check_compat("debian", r20)[0])
        self.assertTrue(_isa.check_compat("rocky", r20)[0])
        self.assertTrue(_isa.check_compat("netbsd", r20)[0])
        self.assertTrue(_isa.check_compat("freebsd", r20)[0])
        self.assertFalse(_isa.check_compat("devuan", r20)[0])
        self.assertFalse(_isa.check_compat("omnios", r23)[0])
        self.assertFalse(_isa.check_compat("windows", r23)[0])

    def test_win32_constants_no_synthesis_and_dmesg_filter(self) -> None:
        self.assertEqual(
            dict(_isa._WIN_FEATURES),
            {
                13: "sse3",
                14: "cx16",
                17: "osxsave",
                30: "aes",
                31: "crc32",
                34: "lse",
                36: "ssse3",
                37: "sse4_1",
                38: "sse4_2",
                39: "avx",
                40: "avx2",
                41: "avx512f",
                42: "erms",
                60: "bmi2",
                62: "lse2",
                67: "fp16",
            },
        )
        with (
            mock.patch.object(_isa, "_read_cpu_flags", return_value=("sse3 cx16 osxsave ssse3 sse4_1 sse4_2 avx avx2 bmi2 avx512f", True)),
            mock.patch.dict(os.environ, {"SETUP_CPU_ARCH_OVERRIDE": "x86_64"}, clear=False),
        ):
            host = _isa.detect_host_isa()
            self.assertFalse(host.known)
            for forbidden in ("popcnt", "bmi1", "fma", "movbe", "f16c", "lahf_lm", "lzcnt", "abm", "avx512bw", "avx512cd", "avx512dq", "avx512vl"):
                self.assertNotIn(forbidden, host.flags)
            self.assertTrue(_isa.check_compat("rocky", host)[0])

        dmesg = "\n".join([
            "usb0: <XHCI fake_flag> on pci0",
            "cpu0: <Intel(R)> Features=0x1<SSE3,POPCNT>",
            "  AMD Features=0x2<LAHF,ABM>",
        ])
        parsed = _isa.normalize_flags(_isa._parse_dmesg_flags(dmesg))
        self.assertIn("sse3", parsed)
        self.assertIn("lahf_lm", parsed)
        self.assertIn("abm", parsed)
        self.assertNotIn("fake_flag", parsed)

    def test_detect_overrides_and_unknown_flags(self) -> None:
        with mock.patch.dict(
            os.environ,
            {
                "SETUP_CPU_ARCH_OVERRIDE": "x86_64",
                "SETUP_CPU_FLAGS_OVERRIDE": _V3_FLAGS,
            },
            clear=False,
        ):
            host = _isa.detect_host_isa()
            self.assertEqual(host.arch, "x86_64")
            self.assertEqual(host.tier, "x86-64-v3")
            self.assertTrue(host.known)

        with mock.patch.dict(
            os.environ,
            {"SETUP_CPU_ARCH_OVERRIDE": "aarch64", "SETUP_CPU_FLAGS_OVERRIDE": ""},
            clear=False,
        ):
            host = _isa.detect_host_isa()
            self.assertEqual(host.arch, "arm64")
            self.assertFalse(host.known)
            self.assertTrue(_isa.check_compat("windows", host)[0])
            self.assertFalse(_isa.check_compat("omnios", host)[0])


if __name__ == "__main__":
    unittest.main()
