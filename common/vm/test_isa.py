# ----------------------------------------------------------------
# Tests: Host ISA Tier Detection & Guest Compatibility Matrix
# ----------------------------------------------------------------
"""Unit tests for common/vm/_vm/_isa.py across x86_64, arm64, and riscv64."""

from __future__ import annotations

import os
import unittest
from unittest import mock

from _vm import _isa


class IsaCompatTests(unittest.TestCase):
    """Verify ISA ordering, detection overrides, and check_compat matrix."""

    def test_isa_order_and_floor_separation(self) -> None:
        self.assertEqual(_isa.ISA_ORDER["x86_64"], ("x86-64-v1", "x86-64-v2", "x86-64-v3", "x86-64-v4"))
        self.assertEqual(_isa.ISA_ORDER["arm64"], ("armv8.0-a", "armv8.1-a", "armv8.2-a"))
        self.assertEqual(_isa.ISA_ORDER["riscv64"], ("rva20", "rva22", "rva23"))
        self.assertIn("debian", _isa.TARGET_ISA_FLOOR)
        self.assertIn("devuan", _isa.TARGET_ISA_FLOOR)
        self.assertIsNot(_isa.TARGET_ISA_FLOOR["debian"], _isa.TARGET_ISA_FLOOR["devuan"])
        self.assertEqual(_isa.TARGET_ISA_FLOOR["rocky"]["x86_64"], "x86-64-v3")
        self.assertEqual(_isa.TARGET_ISA_FLOOR["windows"]["x86_64"], "x86-64-v2")
        self.assertEqual(_isa.TARGET_ISA_FLOOR["windows"]["arm64"], "armv8.1-a")
        self.assertIsNone(_isa.TARGET_ISA_FLOOR["windows"]["riscv64"])
        self.assertIsNone(_isa.TARGET_ISA_FLOOR["omnios"]["arm64"])
        self.assertIsNone(_isa.TARGET_ISA_FLOOR["omnios"]["riscv64"])

    def test_x86_64_tiers_matrix(self) -> None:
        v1 = _isa.HostISA("x86_64", "x86-64-v1", frozenset({"sse2"}), True)
        v2 = _isa.HostISA("x86_64", "x86-64-v2", frozenset({"sse4_2", "popcnt"}), True)
        v3 = _isa.HostISA("x86_64", "x86-64-v3", frozenset({"avx2", "bmi1", "bmi2", "fma", "movbe", "f16c"}), True)
        v4 = _isa.HostISA("x86_64", "x86-64-v4", frozenset({"avx512f"}), True)

        self.assertTrue(_isa.check_compat("debian", v1)[0])
        self.assertTrue(_isa.check_compat("devuan", v1)[0])
        self.assertTrue(_isa.check_compat("omnios", v1)[0])
        self.assertFalse(_isa.check_compat("windows", v1)[0])
        self.assertTrue(_isa.check_compat("windows", v2)[0])
        self.assertFalse(_isa.check_compat("rocky", v2)[0])
        self.assertIn("x86-64-v3", _isa.check_compat("rocky", v2)[1])
        self.assertTrue(_isa.check_compat("rocky", v3)[0])
        self.assertTrue(_isa.check_compat("rocky", v4)[0])

    def test_arm64_tiers_matrix(self) -> None:
        a80 = _isa.HostISA("arm64", "armv8.0-a", frozenset({"asimd"}), True)
        a81 = _isa.HostISA("arm64", "armv8.1-a", frozenset({"atomics"}), True)
        a82 = _isa.HostISA("arm64", "armv8.2-a", frozenset({"fp16"}), True)

        self.assertTrue(_isa.check_compat("debian", a80)[0])
        self.assertTrue(_isa.check_compat("rocky", a80)[0])
        self.assertFalse(_isa.check_compat("windows", a80)[0])
        self.assertIn("armv8.1-a", _isa.check_compat("windows", a80)[1])
        self.assertTrue(_isa.check_compat("windows", a81)[0])
        self.assertTrue(_isa.check_compat("windows", a82)[0])
        self.assertFalse(_isa.check_compat("omnios", a82)[0])
        self.assertIn("arm64", _isa.check_compat("omnios", a82)[1])

    def test_riscv64_tiers_matrix(self) -> None:
        r20 = _isa.HostISA("riscv64", "rva20", frozenset({"imafdc"}), True)
        r23 = _isa.HostISA("riscv64", "rva23", frozenset({"rvv"}), True)

        self.assertTrue(_isa.check_compat("debian", r20)[0])
        self.assertTrue(_isa.check_compat("freebsd", r20)[0])
        self.assertFalse(_isa.check_compat("rocky", r23)[0])
        self.assertFalse(_isa.check_compat("netbsd", r23)[0])
        self.assertFalse(_isa.check_compat("omnios", r23)[0])
        self.assertFalse(_isa.check_compat("windows", r23)[0])

    def test_detect_overrides_and_unknown_flags(self) -> None:
        with mock.patch.dict(
            os.environ,
            {
                "SETUP_CPU_ARCH_OVERRIDE": "x86_64",
                "SETUP_CPU_FLAGS_OVERRIDE": "avx2 bmi1 bmi2 fma movbe f16c",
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
