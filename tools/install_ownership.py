#!/usr/bin/env python3
"""Classify installed Panel Sync artifacts without executing them."""
import os
from pathlib import Path
import re
import stat
import sys
import zipfile


MARKER = b"# panel-sync-provider: plasma-multi-monitor-panels\n"


def exists(path):
    return os.path.lexists(path)


def regular(path):
    return stat.S_ISREG(path.lstat().st_mode)


def own_zipapp(path, package):
    try:
        if not regular(path):
            return False
        with path.open("rb") as stream:
            if stream.readline(64) != b"#!/usr/bin/env python3\n":
                return False
        with zipfile.ZipFile(path) as archive:
            names = archive.namelist()
            if len(names) != len(set(names)):
                return False
            cli_name = f"{package}/cli.py"
            main = f"# -*- coding: utf-8 -*-\nimport {package}.cli\n{package}.cli.entrypoint()\n".encode()
            if not all(name in names for name in ("__main__.py", cli_name, f"{package}/__init__.py")):
                return False
            if archive.getinfo("__main__.py").file_size != len(main):
                return False
            if archive.read("__main__.py") != main:
                return False
            if not 0 < archive.getinfo(cli_name).file_size <= 1024 * 1024:
                return False
            cli = archive.read(cli_name)
            return bool(re.search(rb"^def entrypoint\(", cli, re.MULTILINE)
                        and b"from " + package.encode() + b" import __version__" in cli)
    except (OSError, ValueError, RuntimeError, zipfile.BadZipFile, NotImplementedError):
        return False


def matches_unit(path, accepted):
    try:
        if not regular(path) or path.stat().st_size > max(map(len, accepted)):
            return False
        return path.read_bytes() in accepted
    except OSError:
        return False


def present_overrides(home, name, primary, allowed=()):
    directories = {home / ".config/systemd/user", home / ".local/share/systemd/user"}
    for variable, default in (("XDG_CONFIG_HOME", home / ".config"),
                              ("XDG_DATA_HOME", home / ".local/share")):
        root = Path(os.environ.get(variable) or default)
        if root.is_absolute():
            directories.add(root / "systemd/user")
    for directory in directories:
        candidate = directory / name
        if candidate != primary and candidate not in allowed and exists(candidate):
            return True
        if exists(directory / f"{name}.d"):
            return True
    return False


def classify(home, project, legacy=False):
    name = "plasma-taskbar-sync" if legacy else "panel-sync"
    package = "plasma_taskbar_sync" if legacy else "panel_sync"
    executable = home / ".local/bin" / name
    unit = home / ".local/share/systemd/user" / f"{name}.service"
    old_unit = home / ".config/systemd/user" / f"{name}.service"
    units = (unit, old_unit) if legacy else (unit,)
    if present_overrides(home, f"{name}.service", unit, units):
        return "unknown"
    has_command = exists(executable)
    has_units = [p for p in units if exists(p)]
    if not has_command and not has_units:
        return "absent"
    if has_command and not own_zipapp(executable, package):
        return "unknown"
    shipped = (project / "systemd/panel-sync.service").read_bytes()
    if not shipped.startswith(MARKER):
        raise ValueError("missing provider marker in shipped unit")
    unmarked = shipped.removeprefix(MARKER)
    accepted = [shipped]
    if has_command:
        accepted.append(unmarked)
    if legacy:
        # Historical units are unmarked and need a proven legacy zipapp.
        if not has_command:
            return "unknown"
        old = unmarked.replace(b"/panel-sync watch", b"/plasma-taskbar-sync watch")
        accepted = [old, old.replace(b" plasma-plasmashell.service", b"")]
        for description in (b"Keep KDE Plasma taskbar launchers in sync",
                            b"Keep KDE Plasma panels in sync from the primary display"):
            accepted.append(accepted[1].replace(
                b"Keep KDE Plasma panels synchronized across displays", description))
    if any(not matches_unit(p, accepted) for p in has_units):
        return "unknown"
    return "own"


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4):
        raise SystemExit(2)
    print(classify(Path(sys.argv[1]), Path(sys.argv[2]), len(sys.argv) == 4))
