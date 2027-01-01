#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

bin_path="${HOME}/.local/bin/panel-sync"
unit_path="${HOME}/.local/share/systemd/user/panel-sync.service"
legacy_bin_path="${HOME}/.local/bin/plasma-taskbar-sync"
legacy_unit_path="${HOME}/.local/share/systemd/user/plasma-taskbar-sync.service"
legacy_old_unit_path="${HOME}/.config/systemd/user/plasma-taskbar-sync.service"

usage() {
    echo "Usage: $0" >&2
    exit 2
}

[ "$#" -eq 0 ] || usage

ownership=$(python3 "${project_dir}/tools/install_ownership.py" "${HOME}" "${project_dir}")
if [ "${ownership}" = unknown ]; then
    echo "Cannot uninstall: another provider or unrecognized panel-sync installation is present." >&2
    echo "No program, unit, or recovery data was changed." >&2
    exit 1
fi
legacy_ownership=$(python3 "${project_dir}/tools/install_ownership.py" "${HOME}" "${project_dir}" legacy)
removed_unit=0
if [ "${ownership}" = own ]; then
    if [ -f "${unit_path}" ]; then
        removed_unit=1
        if command -v systemctl >/dev/null 2>&1; then
            systemctl --user disable --now panel-sync.service >/dev/null 2>&1 || true
        fi
    fi
    rm -f -- "${bin_path}" "${unit_path}"
fi
if [ "${legacy_ownership}" = own ]; then
    if [ -f "${legacy_unit_path}" ] || [ -f "${legacy_old_unit_path}" ]; then
        removed_unit=1
        if command -v systemctl >/dev/null 2>&1; then
            systemctl --user disable --now plasma-taskbar-sync.service >/dev/null 2>&1 || true
        fi
    fi
    rm -f -- "${legacy_bin_path}" "${legacy_unit_path}" "${legacy_old_unit_path}"
elif [ "${legacy_ownership}" = unknown ]; then
    echo "Unrecognized legacy artifacts left untouched." >&2
fi
if [ "${removed_unit}" = 1 ] && command -v systemctl >/dev/null 2>&1; then
    systemctl --user daemon-reload >/dev/null 2>&1 || true
fi
echo "Removed owned program and service if present. Saved state and backups retained."
