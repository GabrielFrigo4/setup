# ----------------------------------------------------------------
# Module: Unified Guest Provisioning Profile Resolver
# ----------------------------------------------------------------
"""Composable guest provisioning layers, CLI flags, and indented prompts."""

from __future__ import annotations

__lazy_modules__ = ["shlex"]

import os
import sys
import shlex
from dataclasses import dataclass
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from collections.abc import Mapping

from . import defaults, ui

BASE_RECIPES_ALL = ("base", "server", "desktop")
BASE_RECIPES_CONTAINER = ("base", "server")
DERIVED_RECIPES_BAREMETAL = (
    "dev",
    "icpc",
    "contest",
    "ai",
    "security",
    "workspace",
    "virtualization",
    "host",
)
DERIVED_RECIPES_VM = (
    "dev",
    "icpc",
    "contest",
    "ai",
    "security",
    "workspace",
    "virtualization",
)
DERIVED_RECIPES_CONTAINER = (
    "dev",
    "icpc",
    "contest",
    "ai",
    "security",
    "workspace",
)

VALID_SETUP_PROFILES = (
    "base",
    "shells",
    "server",
    "desktop",
    "dev",
    "dev-host",
    "icpc",
    "contest",
    "ai",
    "security",
    "workspace",
    "virtualization",
    "host",
)

_RECIPE_ALIASES = {
    "dev-host": "dev",
}

VALID_EDITORS = ("emacs", "helix", "neovim", "vim")

_EDITOR_ALIASES = {
    "0": "all",
    "1": "emacs",
    "2": "helix",
    "3": "neovim",
    "4": "vim",
    "nvim": "neovim",
    "hx": "helix",
}


def _recipe_groups(context: str = "vm") -> tuple[tuple[str, ...], tuple[str, ...]]:
    """Return (base_recipes, derived_recipes) allowed for CONTEXT."""
    if context == "container":
        return BASE_RECIPES_CONTAINER, DERIVED_RECIPES_CONTAINER
    if context == "bare-metal":
        return BASE_RECIPES_ALL, DERIVED_RECIPES_BAREMETAL
    return BASE_RECIPES_ALL, DERIVED_RECIPES_VM


def render_recipe_grid(context: str = "vm") -> str:
    """Format an aligned 3-column recipe table for interactive prompts."""
    bases, derived = _recipe_groups(context)
    lines: list[str] = [f"    Padrão:      0) {'nenhuma (padrão)':<15}"]
    idx = 1
    base_cells = []
    for name in bases:
        base_cells.append(f"{idx:>2}) {name:<15}")
        idx += 1
    lines.append("    Base:       " + " ".join(base_cells).rstrip())
    for row_start in range(0, len(derived), 3):
        chunk = derived[row_start : row_start + 3]
        cells = []
        for name in chunk:
            cells.append(f"{idx:>2}) {name:<15}")
            idx += 1
        prefix = "    Derivadas:  " if row_start == 0 else "                "
        lines.append(prefix + " ".join(cells).rstrip())
    return "\n".join(lines)


def render_editors_grid() -> str:
    """Format an aligned single-line editors table for interactive prompts."""
    items = [("0", "all")] + [(str(i + 1), ed) for i, ed in enumerate(VALID_EDITORS)]
    cells = [f"{k}) {v:<10}" for k, v in items]
    return "    " + " ".join(cells).rstrip()


def normalize_setup_profiles(spec: str, context: str = "vm") -> str | None:
    """Normalize a Setup recipe spec (empty, number, name, or CSV)."""
    raw = spec.strip().lower()
    if not raw or raw in ("0", "none", "nenhuma", "no", "nao", "não"):
        return ""
    bases, derived = _recipe_groups(context)
    ordered = bases + derived
    num_map = {str(i + 1): name for i, name in enumerate(ordered)}
    picked: list[str] = []
    for tok in raw.split(","):
        t = tok.strip()
        if not t:
            continue
        if t in ("0", "none", "nenhuma"):
            continue
        item = num_map.get(t, _RECIPE_ALIASES.get(t, t))
        if item not in VALID_SETUP_PROFILES:
            ui.err(
                f"Receita de setup inválida: '{tok}' "
                "(use base, server, desktop, dev, icpc, contest, ai, security, workspace, virtualization ou shells)."
            )
            return None
        if item not in picked:
            picked.append(item)
    return ",".join(picked)


def valid_setup_profile(name: str) -> bool:
    """Validate a setup.sh recipe name or CSV and emit an error when invalid."""
    return normalize_setup_profiles(name, context="bare-metal") is not None


def normalize_editors(spec: str) -> str | None:
    """Normalize an editors specification ('all', number, name, or CSV)."""
    raw = spec.strip().lower()
    if not raw or raw in ("none", "nenhum", "no", "nao", "não"):
        return ""
    if raw in ("0", "all"):
        return "all"
    picked: list[str] = []
    for tok in raw.split(","):
        item = _EDITOR_ALIASES.get(tok.strip(), tok.strip())
        if not item:
            continue
        if item == "all":
            return "all"
        if item not in VALID_EDITORS:
            ui.err(
                f"Editor inválido: '{tok}' "
                "(use 0/all, 1/emacs, 2/helix, 3/neovim ou 4/vim)."
            )
            return None
        if item not in picked:
            picked.append(item)
    return ",".join(picked)


def _env_int(env: Mapping[str, str], key: str, default: int) -> int:
    raw = env.get(key, "")
    try:
        return int(raw) if raw != "" else default
    except ValueError:
        return default


def _parse_yn(answer: str, default: bool) -> bool:
    val = answer.strip().lower()
    if not val:
        return default
    if val in ("s", "sim", "y", "yes", "1"):
        return True
    if val in ("n", "nao", "não", "no", "0"):
        return False
    return default


@dataclass
class ProvisionProfile:
    """Mutable guest provisioning profile matching profile.sh variables."""

    explicit: int = 0
    shell: int = 1
    profile: int = 1
    setup_clone: int = 1
    setup_run: str = ""
    editors: str = ""
    agents: str = ""
    vault: int = 0
    share: int = -1
    share_mode: str = "rw"
    share_dir: str = ""

    @classmethod
    def from_env(cls, env: Mapping[str, str] | None = None) -> ProvisionProfile:
        """Load profile fields from _prov_* environment variables."""
        src = env if env is not None else os.environ
        return cls(
            explicit=_env_int(src, "_prov_explicit", 0),
            shell=_env_int(src, "_prov_shell", 1),
            profile=_env_int(src, "_prov_profile", 1),
            setup_clone=_env_int(src, "_prov_setup_clone", 1),
            setup_run=src.get("_prov_setup_run", ""),
            editors=src.get("_prov_editors", ""),
            agents=src.get("_prov_agents", ""),
            vault=_env_int(src, "_prov_vault", 0),
            share=_env_int(src, "_prov_share", -1),
            share_mode=src.get("_prov_share_mode", "rw") or "rw",
            share_dir=src.get("_prov_share_dir", ""),
        )

    def reset(self) -> None:
        """Reset all fields to the default VM composable profile."""
        self.explicit = 0
        self.shell = 1
        self.profile = 1
        self.setup_clone = 1
        self.setup_run = ""
        self.editors = ""
        self.agents = ""
        self.vault = 0
        self.share = -1
        self.share_mode = "rw"
        self.share_dir = ""

    def clear_layers(self) -> None:
        """Disable all provisioning layers and host share."""
        self.shell = 0
        self.profile = 0
        self.setup_clone = 0
        self.setup_run = ""
        self.editors = ""
        self.agents = ""
        self.vault = 0
        if self.share == -1:
            self.share = 0

    def apply_with(self, spec: str) -> bool:
        """Replace layers from a comma-separated --with specification."""
        self.shell = 0
        self.profile = 0
        self.setup_clone = 0
        self.setup_run = ""
        self.editors = ""
        self.agents = ""
        self.vault = 0
        self.share = 0
        for tok in spec.split(","):
            if not tok:
                continue
            if tok in ("none", "vanilla"):
                self.clear_layers()
                self.share = 0
            elif tok == "shell":
                self.shell = 1
            elif tok == "profile":
                self.profile = 1
            elif tok == "setup":
                self.setup_clone = 1
            elif tok.startswith("setup:"):
                prof = tok[6:]
                if not valid_setup_profile(prof):
                    return False
                self.setup_clone = 1
                self.setup_run = prof
            elif tok == "editors":
                self.editors = "all"
            elif tok.startswith("editors:"):
                norm = normalize_editors(tok[8:])
                if norm is None:
                    return False
                self.editors = norm
            elif tok == "agents":
                self.agents = "all"
            elif tok.startswith("agents:"):
                self.agents = tok[7:] or "all"
            elif tok == "vault":
                self.vault = 1
            elif tok in ("nfs", "share"):
                self.share = 1
            elif tok == "all":
                self.shell = 1
                self.profile = 1
                self.setup_clone = 1
                self.setup_run = "dev"
                self.editors = "all"
                self.vault = 1
                self.share = 1
            else:
                ui.err(f"Camada inválida em --with: '{tok}'")
                return False
        return True

    def apply_setup(self, name: str) -> bool:
        """Enable Setup clone and optional recipe execution."""
        norm = normalize_setup_profiles(name, context="bare-metal")
        if norm is None:
            return False
        self.setup_clone = 1
        self.setup_run = norm
        return True

    def is_empty(self) -> bool:
        """Return True when no bootstrap layer, editors, vault, or share is enabled."""
        return (
            self.shell == 0
            and self.profile == 0
            and self.setup_clone == 0
            and not self.editors
            and not self.agents
            and self.vault == 0
            and self.share <= 0
        )

    def is_server(self) -> bool:
        """Return True when the selected Setup recipe targets hardened server mode."""
        return "server" in [t.strip() for t in self.setup_run.split(",") if t.strip()]

    def layers_str(self, include_vault: bool = False) -> str:
        """Format enabled layers in canonical order: Shell, Setup, Profile, Vault, Editors."""
        layers: list[str] = []
        if self.shell == 1:
            layers.append("shell")
        if self.setup_clone == 1:
            layers.append(f"setup:{self.setup_run}" if self.setup_run else "setup")
        if self.profile == 1:
            layers.append("profile")
        if include_vault and self.vault == 1:
            layers.append("vault")
        if self.editors:
            layers.append(
                "editors" if self.editors == "all" else f"editors:{self.editors}"
            )
        if self.agents:
            layers.append(
                "agents" if self.agents == "all" else f"agents:{self.agents}"
            )
        return ",".join(layers) if layers else "none"

    def summary(self) -> str:
        """Return a concise single-line summary for dry-run output."""
        layers = self.layers_str(include_vault=False)
        vstr = "yes" if self.vault == 1 else "no"
        sstr = "yes" if self.share == 1 else ("no" if self.share == 0 else "auto")
        return f"({layers}) vault={vstr} share={sstr}"

    def to_boot_argv(self) -> list[str]:
        """Return bootstrap.sh CLI arguments as an argv list."""
        argv = ["--with", self.layers_str(include_vault=True)]
        if self.share == 1:
            argv.append("--share-ro" if self.share_mode == "ro" else "--share")
            if self.share_dir:
                argv.extend(["--share-dir", self.share_dir])
        elif self.share == 0:
            argv.append("--no-share")
        return argv

    def to_boot_flags(self) -> str:
        """Return space-joined bootstrap.sh flags matching profile.sh output."""
        return " ".join(self.to_boot_argv())

    def prompt_interactive(self, label: str = "guest", context: str = "vm") -> None:
        """Prompt interactively in canonical order: Shell => Setup => Profile => Vault => Editors."""
        if self.explicit == 1 or self.vault == 1:
            return
        if not ui.is_interactive():
            return
        sys.stderr.write(f"Componentes ({label}):\n")
        _, ans_shell = ui.prompt("Shell? [S/n]: ", "s")
        self.shell = 1 if _parse_yn(ans_shell, True) else 0

        _, ans_setup = ui.prompt("Setup? [S/n]: ", "s")
        self.setup_clone = 1 if _parse_yn(ans_setup, True) else 0
        self.setup_run = ""
        if self.setup_clone == 1:
            sys.stderr.write(
                "  Receita (número, nome ou CSV ex: dev,ai):\n"
                f"{render_recipe_grid(context)}\n"
            )
            _, ans_rec = ui.prompt("  ↳ Receita [0]: ", "0")
            norm_rec = normalize_setup_profiles(ans_rec, context=context)
            if norm_rec is None:
                ui.warn(f"Receita '{ans_rec}' inválida; mantendo nenhuma.")
                self.setup_run = ""
            else:
                self.setup_run = norm_rec

        _, ans_prof = ui.prompt("Profile? [S/n]: ", "s")
        self.profile = 1 if _parse_yn(ans_prof, True) else 0

        _, ans_vault = ui.prompt("Vault? [s/N]: ", "n")
        self.vault = 1 if _parse_yn(ans_vault, False) else 0

        _, ans_ed = ui.prompt("Editors? [s/N]: ", "n")
        self.editors = ""
        if _parse_yn(ans_ed, False):
            sys.stderr.write(
                "  Editores (Enter = all | número, nome ou CSV ex: vim,neovim):\n"
                f"{render_editors_grid()}\n"
            )
            _, ans_list = ui.prompt("  ↳ Editores [all]: ", "all")
            norm = normalize_editors(ans_list or "all")
            self.editors = norm if norm is not None else "all"

        _, ans_ag = ui.prompt("Agents? [s/N]: ", "n")
        self.agents = "antigravity" if _parse_yn(ans_ag, False) else ""

        if self.is_empty() and self.share == -1:
            self.share = 0

    def consume_flag(self, args: list[str]) -> tuple[bool, int]:
        """Consume one provisioning flag from args; raise ValueError on bad input."""
        if not args:
            return False, 0
        flag = args[0]
        if flag in ("--none", "--vanilla"):
            self.clear_layers()
            self.share = 0
            self.explicit = 1
            return True, 1
        if flag == "--shell":
            self.shell = 1
            self.explicit = 1
            return True, 1
        if flag == "--no-shell":
            self.shell = 0
            self.explicit = 1
            return True, 1
        if flag == "--profile":
            self.profile = 1
            self.explicit = 1
            return True, 1
        if flag == "--no-profile":
            self.profile = 0
            self.explicit = 1
            return True, 1
        if flag == "--setup":
            if len(args) >= 2 and not args[1].startswith("-"):
                if not self.apply_setup(args[1]):
                    raise ValueError(flag)
                self.explicit = 1
                return True, 2
            self.setup_clone = 1
            self.setup_run = ""
            self.explicit = 1
            return True, 1
        if flag.startswith("--setup="):
            if not self.apply_setup(flag.split("=", 1)[1]):
                raise ValueError(flag)
            self.explicit = 1
            return True, 1
        if flag == "--no-setup":
            self.setup_clone = 0
            self.setup_run = ""
            self.explicit = 1
            return True, 1
        if flag == "--editors":
            if len(args) >= 2 and not args[1].startswith("-"):
                norm = normalize_editors(args[1])
                if norm is None:
                    raise ValueError(flag)
                self.editors = norm
                self.explicit = 1
                return True, 2
            self.editors = "all"
            self.explicit = 1
            return True, 1
        if flag.startswith("--editors="):
            norm = normalize_editors(flag.split("=", 1)[1])
            if norm is None:
                raise ValueError(flag)
            self.editors = norm
            self.explicit = 1
            return True, 1
        if flag == "--no-editors":
            self.editors = ""
            self.explicit = 1
            return True, 1
        if flag == "--agents":
            if len(args) >= 2 and not args[1].startswith("-"):
                self.agents = args[1]
                self.explicit = 1
                return True, 2
            self.agents = "antigravity"
            self.explicit = 1
            return True, 1
        if flag.startswith("--agents="):
            self.agents = flag.split("=", 1)[1] or "antigravity"
            self.explicit = 1
            return True, 1
        if flag == "--no-agents":
            self.agents = ""
            self.explicit = 1
            return True, 1
        if flag == "--with":
            if len(args) < 2 or not self.apply_with(args[1]):
                raise ValueError(flag)
            self.explicit = 1
            return True, 2
        if flag.startswith("--with="):
            if not self.apply_with(flag.split("=", 1)[1]):
                raise ValueError(flag)
            self.explicit = 1
            return True, 1
        if flag == "--vault":
            self.vault = 1
            return True, 1
        if flag == "--no-vault":
            self.vault = 0
            return True, 1
        if flag in ("--nfs", "--share", "--share-ro"):
            self.share = 1
            self.share_mode = "ro" if flag == "--share-ro" else "rw"
            if len(args) >= 2 and not args[1].startswith("-"):
                valid = defaults.validate_share_dir(args[1], self.share_mode)
                if valid is None:
                    raise ValueError(flag)
                self.share_dir = valid
                return True, 2
            return True, 1
        if flag == "--share-dir":
            if len(args) < 2:
                raise ValueError(flag)
            valid = defaults.validate_share_dir(args[1], self.share_mode or "rw")
            if valid is None:
                raise ValueError(flag)
            self.share_dir = valid
            return True, 2
        if flag in ("--no-nfs", "--no-share"):
            self.share = 0
            return True, 1
        return False, 0

    def to_shell_assignments(self, shift: int | None = None) -> str:
        """Serialize fields as POSIX shell variable assignments."""
        pairs = [
            ("_prov_explicit", str(self.explicit)),
            ("_prov_shell", str(self.shell)),
            ("_prov_profile", str(self.profile)),
            ("_prov_setup_clone", str(self.setup_clone)),
            ("_prov_setup_run", self.setup_run),
            ("_prov_editors", self.editors),
            ("_prov_agents", self.agents),
            ("_prov_vault", str(self.vault)),
            ("_prov_share", str(self.share)),
            ("_prov_share_mode", self.share_mode),
            ("_prov_share_dir", self.share_dir),
        ]
        if shift is not None:
            pairs.append(("_prov_shift", str(shift)))
        return "\n".join(f"{k}={shlex.quote(v)}" for k, v in pairs)
