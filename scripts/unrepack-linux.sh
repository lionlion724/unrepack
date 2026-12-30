#!/usr/bin/env bash
# Launch the Windows unrepack CLI under Wine, optionally contained by a
# systemd cgroup memory limit on Linux. Upstream Wine does not implement the
# Windows Job Object memory-limit APIs used by the native Windows build.
set -euo pipefail

die() {
    printf 'unrepack-linux: error: %s\n' "$*" >&2
    exit 2
}

parse_memory_limit() {
    local raw="$1" digits unit number factor max
    raw="${raw//[[:space:]]/}"
    [[ "$raw" =~ ^([0-9]+)([bBkKmMgGtT]([iI]?[bB])?)$ ]] \
        || die "invalid memory limit '$1'; use a value such as 512M or 5G"
    digits="${BASH_REMATCH[1]}"
    unit="${BASH_REMATCH[2],,}"
    number=$((10#$digits))
    ((number > 0)) || die "memory limit must be greater than zero"
    case "$unit" in
        b) factor=1 ;;
        k|kb|kib) factor=$((1 << 10)) ;;
        m|mb|mib) factor=$((1 << 20)) ;;
        g|gb|gib) factor=$((1 << 30)) ;;
        t|tb|tib) factor=$((1 << 40)) ;;
        *) die "unsupported memory limit unit '$unit'" ;;
    esac
    max=9223372036854775807
    ((number <= max / factor)) || die "memory limit '$1' is too large"
    printf '%s\n' "$((number * factor))"
}

memory_limit=""
forwarded=()
while (($#)); do
    case "$1" in
        --memory-limit)
            (($# >= 2)) || die "--memory-limit needs a value, for example 5G"
            [[ -z "$memory_limit" ]] || die "--memory-limit may be specified only once"
            memory_limit="$(parse_memory_limit "$2")"
            shift 2
            ;;
        --memory-limit=*)
            [[ -z "$memory_limit" ]] || die "--memory-limit may be specified only once"
            memory_limit="$(parse_memory_limit "${1#*=}")"
            shift
            ;;
        --)
            forwarded+=("$1")
            shift
            forwarded+=("$@")
            break
            ;;
        *)
            forwarded+=("$1")
            shift
            ;;
    esac
done

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${UNREPACK_EXE:-}" ]]; then
    for candidate in \
        "$script_dir/../target/release/unrepack.exe" \
        "$script_dir/../unrepack.exe" \
        "$script_dir/unrepack.exe"; do
        if [[ -f "$candidate" ]]; then
            UNREPACK_EXE="$candidate"
            break
        fi
    done
fi
[[ -n "${UNREPACK_EXE:-}" && -f "$UNREPACK_EXE" ]] \
    || die "cannot find unrepack.exe; set UNREPACK_EXE to its full path"

wine_bin="${WINE_BIN:-${WINE:-wine}}"
command -v "$wine_bin" >/dev/null 2>&1 \
    || die "Wine executable '$wine_bin' was not found (set WINE or WINE_BIN)"

if [[ -z "$memory_limit" ]]; then
    exec "$wine_bin" "$UNREPACK_EXE" "${forwarded[@]}"
fi

command -v systemd-run >/dev/null 2>&1 \
    || die "systemd-run is required for --memory-limit on Linux; use systemd with a user manager"
printf 'unrepack-linux: limiting the Wine process tree to %s bytes with systemd MemoryMax\n' \
    "$memory_limit" >&2
exec systemd-run --user --scope --quiet --property="MemoryMax=$memory_limit" -- \
    "$wine_bin" "$UNREPACK_EXE" "${forwarded[@]}"
