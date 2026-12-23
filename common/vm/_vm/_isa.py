# ----------------------------------------------------------------
# Module: Host ISA Tier Detection & Guest Compatibility Matrix
# ----------------------------------------------------------------
"""Pure-stdlib ISA level detection and guest/distro compatibility checks."""

from __future__ import annotations

import ctypes
import os
import platform
import re
import subprocess
from dataclasses import dataclass
from pathlib import Path

ISA_ORDER: dict[str, tuple[str, ...]] = {
    "x86_64": ("x86-64-v1", "x86-64-v2", "x86-64-v3", "x86-64-v4"),
    "arm64": ("armv8.0-a", "armv8.1-a", "armv8.2-a"),
    "riscv64": ("rva20", "rva22", "rva23"),
}

_X86_TIERS: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("x86-64-v4", ("avx512f", "avx512bw", "avx512cd", "avx512dq", "avx512vl")),
    ("x86-64-v3", ("avx2", "bmi1", "bmi2", "fma", "movbe", "f16c")),
    ("x86-64-v2", ("cx16", "popcnt", "sse3", "sse4_1", "sse4_2", "ssse3")),
)

_ARM_TIERS: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("armv8.2-a", ("fp16", "dcpop", "dpb", "asimdhp")),
    ("armv8.1-a", ("atomics", "lse", "crc32", "asimdrdm")),
)

_RV_TIERS: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("rva23", ("v", "rvv", "zfhmin", "zvbb")),
    ("rva22", ("zba", "zbb", "zbs", "zihintpause")),
)

TARGET_ISA_FLOOR: dict[str, dict[str, str | None]] = {
    "debian": {"x86_64": "x86-64-v1", "arm64": "armv8.0-a", "riscv64": "rva20"},
    "devuan": {"x86_64": "x86-64-v1", "arm64": "armv8.0-a", "riscv64": "rva20"},
    "alpine": {"x86_64": "x86-64-v1", "arm64": "armv8.0-a", "riscv64": "rva20"},
    "rocky": {"x86_64": "x86-64-v3", "arm64": "armv8.0-a", "riscv64": None},
    "freebsd": {"x86_64": "x86-64-v1", "arm64": "armv8.0-a", "riscv64": "rva20"},
    "openbsd": {"x86_64": "x86-64-v1", "arm64": "armv8.0-a", "riscv64": "rva20"},
    "netbsd": {"x86_64": "x86-64-v1", "arm64": "armv8.0-a", "riscv64": None},
    "omnios": {"x86_64": "x86-64-v1", "arm64": None, "riscv64": None},
    "windows": {"x86_64": "x86-64-v2", "arm64": "armv8.1-a", "riscv64": None},
}


@dataclass(frozen=True)
class HostISA:
    """Detected host ISA architecture, tier, raw flags, and certainty."""

    arch: str
    tier: str
    flags: frozenset[str]
    known: bool = True


def normalize_arch(raw: str) -> str:
    """Normalize platform machine tokens to x86_64, arm64, or riscv64."""
    low = (raw or "").strip().lower()
    if low in ("amd64", "x86_64", "x64", "em64t"):
        return "x86_64"
    if low in ("arm64", "aarch64"):
        return "arm64"
    if low in ("riscv64", "riscv64gc"):
        return "riscv64"
    return low or "x86_64"


def _read_text(path: str) -> str:
    try:
        return Path(path).read_text(encoding="utf-8", errors="ignore")
    except OSError:
        return ""


def _run_text(argv: list[str]) -> str:
    try:
        proc = subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, check=False)
        return proc.stdout if proc.returncode == 0 else ""
    except OSError:
        return ""


def _win_cpu_flags() -> str:
    """Probe baseline x86_64/arm64 features on Windows via kernel32."""
    if os.name != "nt":
        return ""
    try:
        fn = ctypes.windll.kernel32.IsProcessorFeaturePresent
        fn.argtypes, fn.restype = [ctypes.c_uint32], ctypes.c_int
    except Exception:
        return ""
    found: list[str] = []
    if fn(13):  # PF_SSE3_INSTRUCTIONS_AVAILABLE
        found.append("sse3")
    if fn(37):  # PF_SSSE3_INSTRUCTIONS_AVAILABLE
        found.append("ssse3")
    if fn(38):  # PF_SSE4_1_INSTRUCTIONS_AVAILABLE
        found.append("sse4_1")
    if fn(39):  # PF_SSE4_2_INSTRUCTIONS_AVAILABLE
        found.append("sse4_2")
    if fn(40):  # PF_AVX_INSTRUCTIONS_AVAILABLE
        found.append("avx")
    if fn(41):  # PF_AVX2_INSTRUCTIONS_AVAILABLE
        found.extend(["avx2", "bmi1", "bmi2", "fma", "movbe", "f16c"])
    if fn(42):  # PF_AVX512F_INSTRUCTIONS_AVAILABLE
        found.extend(["avx512f", "avx512bw", "avx512cd", "avx512dq", "avx512vl"])
    return " ".join(found)


def raw_cpu_flags() -> str:
    """Return normalized lowercase CPU feature flags across supported OSes."""
    if "SETUP_CPU_FLAGS_OVERRIDE" in os.environ:
        return os.environ["SETUP_CPU_FLAGS_OVERRIDE"].lower()
    cpuinfo = _read_text("/proc/cpuinfo")
    if cpuinfo:
        for line in cpuinfo.splitlines():
            if re.match(r"^(flags|Features|isa)\s*:", line):
                return line.split(":", 1)[1].lower()
        return ""
    sysname = platform.system()
    if sysname.startswith("Darwin"):
        return _run_text(["sysctl", "-n", "machdep.cpu.features", "machdep.cpu.leaf7_features"]).lower()
    if sysname.startswith(("FreeBSD", "OpenBSD")):
        log = _run_text(["dmesg"]) or _read_text("/var/run/dmesg.boot")
        tokens = [line.lower() for line in log.splitlines() if line.startswith("cpu0:")]
        for line in log.splitlines():
            if "Features" in line:
                tokens.extend(m.lower() for m in re.findall(r"<([^>]+)>", line))
        return " ".join(tokens)
    if sysname.startswith("SunOS"):
        return _run_text(["isainfo", "-v"]).lower()
    if sysname.startswith("NetBSD"):
        out = _run_text(["cpuctl", "identify", "0"])
        return " ".join(m.lower() for line in out.splitlines() if "features" in line for m in re.findall(r"<([^>]+)>", line))
    return _win_cpu_flags()


def _infer_tier(arch: str, flag_set: frozenset[str]) -> str:
    if arch == "x86_64":
        for tier, reqs in _X86_TIERS:
            if all(r in flag_set for r in reqs) or (tier == "x86-64-v2" and ("pni" in flag_set or "sse3" in flag_set) and all(r in flag_set for r in ("cx16", "popcnt", "sse4_1", "sse4_2", "ssse3"))):
                return tier
        return "x86-64-v1"
    if arch == "arm64":
        for tier, reqs in _ARM_TIERS:
            if any(r in flag_set for r in reqs):
                return tier
        return "armv8.0-a"
    if arch == "riscv64":
        for tier, reqs in _RV_TIERS:
            if any(r in flag_set for r in reqs):
                return tier
        return "rva20"
    return ""


def detect_host_isa() -> HostISA:
    """Detect current host architecture and highest supported ISA tier."""
    arch = normalize_arch(os.environ.get("SETUP_CPU_ARCH_OVERRIDE") or platform.machine() or "x86_64")
    cleaned = re.sub(r"[,\n\t]+", " ", raw_cpu_flags()).strip()
    if not cleaned:
        default_tier = ISA_ORDER[arch][0] if arch in ISA_ORDER else ""
        return HostISA(arch=arch, tier=default_tier, flags=frozenset(), known=False)
    flag_set = frozenset(cleaned.split())
    return HostISA(arch=arch, tier=_infer_tier(arch, flag_set), flags=flag_set, known=True)


def check_compat(target: str, host_isa: HostISA | None = None) -> tuple[bool, str]:
    """Check whether target guest/distro is compatible with host_isa."""
    key = (target or "").strip().lower()
    if key not in TARGET_ISA_FLOOR:
        return True, ""
    host = host_isa if host_isa is not None else detect_host_isa()
    order = ISA_ORDER.get(host.arch)
    if not order:
        return True, ""
    floor = TARGET_ISA_FLOOR[key].get(host.arch)
    if floor is None:
        return False, f"sem suporte para {host.arch}"
    if not host.known:
        return True, ""
    if host.tier not in order or floor not in order:
        return True, ""
    if order.index(host.tier) < order.index(floor):
        return False, f"exige {floor} (host: {host.tier})"
    return True, ""
