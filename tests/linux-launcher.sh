#!/usr/bin/env bash
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
launcher="$root/scripts/unrepack-linux.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
printf 'test executable\n' > "$tmp/unrepack.exe"

cat > "$tmp/bin/fake-wine" <<'WINE'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$WINE_ARGS"
WINE
cat > "$tmp/bin/systemd-run" <<'SYSTEMD'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$SYSTEMD_ARGS"
while (($#)); do
    if [[ "$1" == -- ]]; then
        shift
        exec "$@"
    fi
    shift
done
exit 90
SYSTEMD
chmod +x "$tmp/bin/fake-wine" "$tmp/bin/systemd-run"

PATH="$tmp/bin:$PATH" \
UNREPACK_EXE="$tmp/unrepack.exe" \
WINE=fake-wine \
WINE_ARGS="$tmp/wine.args" \
SYSTEMD_ARGS="$tmp/systemd.args" \
"$launcher" --memory-limit=5G extract 'Game Repack' -o "$tmp/out" --include 'Data/*.pak'

grep -Fxq -- '--property=MemoryMax=5368709120' "$tmp/systemd.args"
grep -Fxq -- 'extract' "$tmp/wine.args"
grep -Fxq -- 'Game Repack' "$tmp/wine.args"
grep -Fxq -- '--include' "$tmp/wine.args"
grep -Fxq -- 'Data/*.pak' "$tmp/wine.args"
! grep -Fq -- '--memory-limit' "$tmp/wine.args"

rm -f "$tmp/systemd.args" "$tmp/wine.args"
PATH="$tmp/bin:$PATH" \
UNREPACK_EXE="$tmp/unrepack.exe" \
WINE=fake-wine \
WINE_ARGS="$tmp/wine.args" \
SYSTEMD_ARGS="$tmp/systemd.args" \
"$launcher" extract 'Game Repack' -o "$tmp/out"
[[ ! -e "$tmp/systemd.args" ]]
grep -Fxq -- 'extract' "$tmp/wine.args"

rm -f "$tmp/wine.args"
if PATH="$tmp/bin:$PATH" \
    UNREPACK_EXE="$tmp/unrepack.exe" \
    WINE=fake-wine \
    WINE_ARGS="$tmp/wine.args" \
    "$launcher" --memory-limit=5PB extract 'Game Repack' -o "$tmp/out"; then
    echo "invalid memory limit unexpectedly succeeded" >&2
    exit 1
fi
[[ ! -e "$tmp/wine.args" ]]

echo "linux launcher smoke test: ok"
