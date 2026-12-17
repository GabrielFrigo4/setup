# ----------------------------------------------------------------
# Module: Unified Guest Provisioning Profile Resolver
# ----------------------------------------------------------------
"""Provisioning profile presets, layer composition, flags, and prompts."""

from __future__ import annotations

__lazy_modules__ = ["shlex"]

import os
import shlex
from dataclasses import dataclass
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from collections.abc import Mapping

from . import defaults, ui

VALID_SETUP_PROFILES = (
    "base",
    "shells",
    "server",
    "dev-host",
    "desktop",
    "dev",
    "icpc",
    "contest",
)


def valid_setup_profile(name: str) -> bool:
    """Validate a setup.sh profile name and emit an error when invalid."""
    if name in VALID_SETUP_PROFILES:
        return True
    ui.err(
        f"Perfil de setup inválido: '{name}' "
        "(use base, shells, server, dev-host, desktop, dev, icpc ou contest)."
    )
    return False


def _env_int(env: Mapping[str, str], key: str, default: int) -> int:
    raw = env.get(key, "")
    try:
        return int(raw) if raw != "" else default
    except ValueError:
        return default


@dataclass
class ProvisionProfile:
    """Mutable guest provisioning profile matching profile.sh variables."""

    preset: str = "env"
    explicit: int = 0
    shell: int = 1
    profile: int = 1
    setup_clone: int = 1
    setup_run: str = ""
    vault: int = 0
    share: int = -1
    share_mode: str = "rw"
    share_dir: str = ""

    @classmethod
    def from_env(cls, env: Mapping[str, str] | None = None) -> ProvisionProfile:
        """Load profile fields from _prov_* environment variables."""
        src = env if env is not None else os.environ
        return cls(
            preset=src.get("_prov_preset", "env") or "env",
            explicit=_env_int(src, "_prov_explicit", 0),
            shell=_env_int(src, "_prov_shell", 1),
            profile=_env_int(src, "_prov_profile", 1),
            setup_clone=_env_int(src, "_prov_setup_clone", 1),
            setup_run=src.get("_prov_setup_run", ""),
            vault=_env_int(src, "_prov_vault", 0),
            share=_env_int(src, "_prov_share", -1),
            share_mode=src.get("_prov_share_mode", "rw") or "rw",
            share_dir=src.get("_prov_share_dir", ""),
        )

    def reset(self) -> None:
        """Reset all fields to the default env profile."""
        self.preset = "env"
        self.explicit = 0
        self.shell = 1
        self.profile = 1
        self.setup_clone = 1
        self.setup_run = ""
        self.vault = 0
        self.share = -1
        self.share_mode = "rw"
        self.share_dir = ""

    def apply_preset(self, name: str) -> bool:
        """Apply a named preset, preserving an explicit share override."""
        if name in ("virgin", "bare", "none"):
            self.preset = "virgin"
            self.shell = 0
            self.profile = 0
            self.setup_clone = 0
            self.setup_run = ""
            if self.share == -1:
                self.share = 0
            return True
        if name == "shell":
            self.preset = "shell"
            self.shell = 1
            self.profile = 0
            self.setup_clone = 0
            self.setup_run = ""
            if self.share == -1:
                self.share = 0
            return True
        if name == "env":
            self.preset = "env"
            self.shell = 1
            self.profile = 1
            self.setup_clone = 1
            self.setup_run = ""
            return True
        if name in ("server", "dev"):
            self.preset = name
            self.shell = 1
            self.profile = 1
            self.setup_clone = 1
            self.setup_run = name
            return True
        if name in ("icpc", "sbc"):
            self.preset = "icpc"
            self.shell = 1
            self.profile = 0
            self.setup_clone = 1
            self.setup_run = "icpc"
            return True
        if name == "contest":
            self.preset = "contest"
            self.shell = 1
            self.profile = 0
            self.setup_clone = 1
            self.setup_run = "contest"
            return True
        ui.err(
            f"Perfil de provisionamento inválido: '{name}' "
            "(use virgin, shell, env, server, dev, icpc ou contest)."
        )
        return False

    def apply_with(self, spec: str) -> bool:
        """Replace layers from a comma-separated --with specification."""
        self.preset = "custom"
        self.shell = 0
        self.profile = 0
        self.setup_clone = 0
        self.setup_run = ""
        self.vault = 0
        self.share = 0
        for tok in spec.split(","):
            if not tok:
                continue
            if tok in ("none", "virgin"):
                self.shell = 0
                self.profile = 0
                self.setup_clone = 0
                self.setup_run = ""
                self.vault = 0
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
            elif tok == "vault":
                self.vault = 1
            elif tok in ("nfs", "share"):
                self.share = 1
            elif tok == "all":
                self.shell = 1
                self.profile = 1
                self.setup_clone = 1
                self.setup_run = "dev"
                self.vault = 1
                self.share = 1
            else:
                ui.err(f"Camada inválida em --with: '{tok}'")
                return False
        return True

    def apply_setup(self, name: str) -> bool:
        """Enable env layers plus execution of the given setup.sh profile."""
        if not valid_setup_profile(name):
            return False
        self.preset = f"setup:{name}"
        self.shell = 1
        self.profile = 1
        self.setup_clone = 1
        self.setup_run = name
        return True

    def is_virgin(self) -> bool:
        """Return True when no bootstrap layer, vault, or share is enabled."""
        return (
            self.shell == 0
            and self.profile == 0
            and self.setup_clone == 0
            and self.vault == 0
            and self.share <= 0
        )

    def is_server(self) -> bool:
        """Return True when the selected profile targets hardened server mode."""
        return self.preset == "server" or self.setup_run == "server"

    def layers_str(self, include_vault: bool = False) -> str:
        """Format enabled layers as a comma-separated string."""
        layers: list[str] = []
        if self.shell == 1:
            layers.append("shell")
        if self.profile == 1:
            layers.append("profile")
        if self.setup_clone == 1:
            layers.append(f"setup:{self.setup_run}" if self.setup_run else "setup")
        if include_vault and self.vault == 1:
            layers.append("vault")
        return ",".join(layers) if layers else "none"

    def summary(self) -> str:
        """Return a concise single-line summary for dry-run output."""
        layers = self.layers_str(include_vault=False)
        vstr = "yes" if self.vault == 1 else "no"
        sstr = "yes" if self.share == 1 else ("no" if self.share == 0 else "auto")
        return f"{self.preset} ({layers}) vault={vstr} share={sstr}"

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

    def prompt_interactive(self, label: str = "guest") -> None:
        """Prompt interactively for preset and Vault when not set explicitly."""
        if self.explicit == 1 or self.vault == 1:
            return
        if not ui.is_interactive():
            return
        answered, choice = ui.prompt(
            f"Perfil ({label}) "
            "[1:virgin 2:shell 3:env(padrão) 4:server 5:dev 6:icpc 7:contest]: ",
            "3",
        )
        if not answered:
            choice = "3"
        mapping = {
            "": "env",
            "3": "env",
            "env": "env",
            "1": "virgin",
            "virgin": "virgin",
            "bare": "virgin",
            "none": "virgin",
            "2": "shell",
            "shell": "shell",
            "4": "server",
            "server": "server",
            "5": "dev",
            "dev": "dev",
            "6": "icpc",
            "icpc": "icpc",
            "sbc": "icpc",
            "7": "contest",
            "contest": "contest",
        }
        chosen = mapping.get(choice)
        if chosen is None:
            ui.warn(f"Opção '{choice}' inválida; usando padrão 'env'.")
            chosen = "env"
        self.apply_preset(chosen)
        if self.preset != "virgin" and ui.confirm("Incluir Vault privado?"):
            self.vault = 1

    def consume_flag(self, args: list[str]) -> tuple[bool, int]:
        """Consume one provisioning flag from args; raise ValueError on bad input."""
        if not args:
            return False, 0
        flag = args[0]
        simple_presets = {
            "--virgin": "virgin",
            "--bare": "virgin",
            "--no-bootstrap": "virgin",
            "--shell": "shell",
            "--env": "env",
            "--server": "server",
            "--dev": "dev",
            "--icpc": "icpc",
            "--sbc": "icpc",
            "--contest": "contest",
        }
        if flag in simple_presets:
            self.apply_preset(simple_presets[flag])
            self.explicit = 1
            return True, 1
        if flag in ("--preset", "--mode"):
            if len(args) < 2 or not self.apply_preset(args[1]):
                raise ValueError(flag)
            self.explicit = 1
            return True, 2
        if flag.startswith(("--preset=", "--mode=")):
            if not self.apply_preset(flag.split("=", 1)[1]):
                raise ValueError(flag)
            self.explicit = 1
            return True, 1
        if flag == "--setup":
            if len(args) >= 2 and not args[1].startswith("-"):
                if not self.apply_setup(args[1]):
                    raise ValueError(flag)
                self.explicit = 1
                return True, 2
            self.apply_setup("server")
            self.explicit = 1
            return True, 1
        if flag.startswith("--setup="):
            if not self.apply_setup(flag.split("=", 1)[1]):
                raise ValueError(flag)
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
            ("_prov_preset", self.preset),
            ("_prov_explicit", str(self.explicit)),
            ("_prov_shell", str(self.shell)),
            ("_prov_profile", str(self.profile)),
            ("_prov_setup_clone", str(self.setup_clone)),
            ("_prov_setup_run", self.setup_run),
            ("_prov_vault", str(self.vault)),
            ("_prov_share", str(self.share)),
            ("_prov_share_mode", self.share_mode),
            ("_prov_share_dir", self.share_dir),
        ]
        if shift is not None:
            pairs.append(("_prov_shift", str(shift)))
        return "\n".join(f"{k}={shlex.quote(v)}" for k, v in pairs)
