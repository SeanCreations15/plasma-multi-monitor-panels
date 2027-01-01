#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
test_root=$(mktemp -d -t panel-sync-install.XXXXXX)
trap 'rm -rf -- "${test_root}"' EXIT HUP INT TERM

test_home="${test_root}/home"
test_bin="${test_root}/bin"
systemctl_log="${test_root}/systemctl.log"
mkdir -p "${test_home}" "${test_bin}"

cat > "${test_bin}/systemctl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "${SYSTEMCTL_LOG}"
EOF
chmod 755 "${test_bin}/systemctl"

for command_name in qdbus6 kbuildsycoca6 kscreen-doctor; do
    cat > "${test_bin}/${command_name}" <<'EOF'
#!/bin/sh
exit 0
EOF
    chmod 755 "${test_bin}/${command_name}"
done

export HOME="${test_home}"
export SYSTEMCTL_LOG="${systemctl_log}"
PATH="${test_bin}:${PATH}"
export PATH

cd "${project_dir}"

legacy_bin="${test_home}/.local/bin/plasma-taskbar-sync"
legacy_unit="${test_home}/.local/share/systemd/user/plasma-taskbar-sync.service"
legacy_old_unit="${test_home}/.config/systemd/user/plasma-taskbar-sync.service"
legacy_state_dir="${test_home}/.local/state/plasma-taskbar-sync"
mkdir -p \
    "$(dirname -- "${legacy_bin}")" \
    "$(dirname -- "${legacy_unit}")" \
    "$(dirname -- "${legacy_old_unit}")" \
    "${legacy_state_dir}/backups"
# Build a fixture matching the former public program's historical zipapp.
legacy_src="${test_root}/legacy-src"
mkdir -p "${legacy_src}/plasma_taskbar_sync"
printf '__version__ = "0.1"\n' > "${legacy_src}/plasma_taskbar_sync/__init__.py"
printf 'from plasma_taskbar_sync import __version__\ndef entrypoint(): pass\n' > "${legacy_src}/plasma_taskbar_sync/cli.py"
make_legacy() {
    python3 -m zipapp "${legacy_src}" -m plasma_taskbar_sync.cli:entrypoint -p '/usr/bin/env python3' -o "${legacy_bin}"
    sed '1d;s@/panel-sync watch@/plasma-taskbar-sync watch@' systemd/panel-sync.service > "${legacy_unit}"
    cp "${legacy_unit}" "${legacy_old_unit}"
}
make_legacy
: > "${legacy_state_dir}/state.json"
: > "${legacy_state_dir}/backups/existing-backup"

./install.sh --no-start >/dev/null
executable="${test_home}/.local/bin/panel-sync"
unit="${test_home}/.local/share/systemd/user/panel-sync.service"
[ -x "${executable}" ]
[ -f "${unit}" ]
[ ! -e "${legacy_bin}" ]
[ ! -e "${legacy_unit}" ]
[ ! -e "${legacy_old_unit}" ]
[ ! -e "${legacy_state_dir}" ]
[ -f "${test_home}/.local/state/panel-sync/state.json" ]
[ -f "${test_home}/.local/state/panel-sync/backups/existing-backup" ]
"${executable}" --version >/dev/null
if grep -Eq -- '--user (enable|reenable|restart)' "${systemctl_log}"; then
    echo "install.sh --no-start started the service" >&2
    exit 1
fi

: > "${systemctl_log}"
./install.sh >/dev/null
grep -q -- '--user reenable panel-sync.service' "${systemctl_log}"
grep -q -- '--user restart panel-sync.service' "${systemctl_log}"

state_dir="${test_home}/.local/state/panel-sync"
: > "${state_dir}/state.json"
: > "${state_dir}/sync.lock"
make_legacy
mkdir -p "${legacy_state_dir}"
: > "${legacy_state_dir}/state.json"

: > "${systemctl_log}"
./uninstall.sh >/dev/null
[ ! -e "${executable}" ]
[ ! -e "${unit}" ]
[ -f "${state_dir}/state.json" ]
[ -f "${state_dir}/sync.lock" ]
[ -f "${state_dir}/backups/existing-backup" ]
[ ! -e "${legacy_bin}" ]
[ ! -e "${legacy_unit}" ]
[ ! -e "${legacy_old_unit}" ]
[ -f "${legacy_state_dir}/state.json" ]
grep -q -- '--user disable --now panel-sync.service' "${systemctl_log}"
grep -q -- '--user disable --now plasma-taskbar-sync.service' "${systemctl_log}"
grep -q -- '--user daemon-reload' "${systemctl_log}"


# Shared backups from either provider must never be removed.
for subdir in dusk auto workspace backups; do
    mkdir -p "${state_dir}/${subdir}"
    printf sentinel > "${state_dir}/${subdir}/keep"
done
assert_backups() {
    for subdir in dusk auto workspace backups; do
        [ "$(cat "${state_dir}/${subdir}/keep")" = sentinel ]
    done
    [ -f "${legacy_state_dir}/state.json" ]
}
assert_refused() {
    : > "${systemctl_log}"
    if ./install.sh --no-start > /dev/null 2>&1; then
        echo "Foreign/unknown install unexpectedly accepted" >&2; exit 1
    fi
    if ./uninstall.sh > /dev/null 2>&1; then
        echo "Foreign/unknown uninstall unexpectedly accepted" >&2; exit 1
    fi
    [ ! -s "${systemctl_log}" ]
    assert_backups
}
# Absent pair: uninstall is idempotent and leaves backups.
: > "${systemctl_log}"
./uninstall.sh >/dev/null
[ ! -s "${systemctl_log}" ]
assert_backups
# Dusk marked unit and symlinked executable (do not follow).
printf '#!/bin/sh\nexit 77\n' > "${test_root}/dusk-command"
ln -s "${test_root}/dusk-command" "${executable}"
sed '1s/plasma-multi-monitor-panels/kde-dusk/' systemd/panel-sync.service > "${unit}"
assert_refused
[ -L "${executable}" ]
grep -q 'provider: kde-dusk' "${unit}"
sed '1d' systemd/panel-sync.service > "${unit}"
assert_refused
[ -L "${executable}" ]
rm "${executable}" "${unit}"
# Unknown command and own unit: mixed ownership.
printf custom > "${executable}"
cp systemd/panel-sync.service "${unit}"
assert_refused
[ "$(cat "${executable}")" = custom ]
rm "${executable}" "${unit}"
# An own command with a foreign or custom unit must be left intact.
./install.sh --no-start >/dev/null
cp "${executable}" "${test_root}/own-zipapp"
sed '1s/plasma-multi-monitor-panels/kde-dusk/' systemd/panel-sync.service > "${unit}"
assert_refused
cmp "${executable}" "${test_root}/own-zipapp"
printf custom > "${unit}"
assert_refused
[ "$(cat "${unit}")" = custom ]
rm "${unit}"
# Legacy unmarked shared unit with own command upgrades successfully.
sed '1d' systemd/panel-sync.service > "${unit}"
./install.sh --no-start >/dev/null
cmp "${unit}" systemd/panel-sync.service
# Effective unit overrides must block both operations.
mkdir -p "${test_home}/.config/systemd/user/panel-sync.service.d"
printf custom > "${test_home}/.config/systemd/user/panel-sync.service.d/override.conf"
assert_refused
rm -r "${test_home}/.config/systemd/user/panel-sync.service.d"
# An exact-looking unit reached through a symlink remains unknown.
rm "${unit}"
ln -s "${project_dir}/systemd/panel-sync.service" "${unit}"
assert_refused
[ -L "${unit}" ]
rm "${unit}"
cp systemd/panel-sync.service "${unit}"
# XDG overrides and alternate unit paths must likewise block operations.
export XDG_CONFIG_HOME="${test_root}/xdg-config"
mkdir -p "${XDG_CONFIG_HOME}/systemd/user/panel-sync.service.d"
printf custom > "${XDG_CONFIG_HOME}/systemd/user/panel-sync.service.d/override.conf"
assert_refused
unset XDG_CONFIG_HOME
# Both own orphan variants may be uninstalled.
rm "${unit}"
: > "${systemctl_log}"
./uninstall.sh >/dev/null
[ ! -e "${executable}" ]
[ ! -s "${systemctl_log}" ]
make_legacy
rm "${legacy_unit}" "${legacy_old_unit}"
: > "${systemctl_log}"
./uninstall.sh >/dev/null
[ ! -e "${legacy_bin}" ]
[ ! -s "${systemctl_log}" ]
cp systemd/panel-sync.service "${unit}"
./uninstall.sh >/dev/null
[ ! -e "${unit}" ]
# Unmarked unit alone is ambiguous, never delete it.
sed '1d' systemd/panel-sync.service > "${unit}"
assert_refused
[ -f "${unit}" ]
rm "${unit}"
# Unrecognized legacy artifacts stay untouched.
printf custom > "${legacy_bin}"
printf custom > "${legacy_unit}"
./install.sh --no-start >/dev/null
./uninstall.sh >/dev/null
[ "$(cat "${legacy_bin}")" = custom ]
[ "$(cat "${legacy_unit}")" = custom ]
assert_backups

if ./uninstall.sh --purge >/dev/null 2>&1; then
    echo "uninstall.sh still accepts --purge" >&2
    exit 1
fi

trap - EXIT HUP INT TERM
rm -rf -- "${test_root}"
