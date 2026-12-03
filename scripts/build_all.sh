#!/usr/bin/env bash
#
# FFBE Offline localization - cross-platform (Linux/macOS) entry point.
# Mirrors build_all.ps1: same steps, same defaults, same output layout.
#
# Usage:
#   ./build_all.sh                      # interactive menu
#   ./build_all.sh 0                    # full build (steps 1-9)
#   ./build_all.sh 7 --drop-rate-mult 2 --drop-count-mult 5 --lapis-mult 1
#   ./build_all.sh 8
#   ./build_all.sh a                    # patch + sign APK
#   ./build_all.sh s                    # localization coverage report
#   ./build_all.sh c                    # clean work/ and release_repack/
#
# Flags:
#   --action N              Same as the positional action (0-9, a, s, c)
#   --channel official|beta Manifest channel (default: official)
#   --no-fetch-latest       Use the local release/latest.json without network fetch
#   --drop-rate-mult N      Battle drop rate multiplier (default: 10)
#   --drop-count-mult N     Drop count / Gil / EXP multiplier (default: 10)
#   --lapis-mult N          Mission challenge Lapis multiplier (default: 10)
#   -h, --help              Show this help
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Paths can be overridden with environment variables (useful on machines with
# a small workspace but a large scratch disk, e.g. FFBE_RELEASE_DIR=/tmp/release).
ARCHIVE_ZIP="${FFBE_ARCHIVE_ZIP:-$ROOT/source/FFBE_GL.zip}"
ARCHIVE="${FFBE_ARCHIVE_DIR:-$ROOT/source/archive}"
OFFLINE_ROOT="${FFBE_OFFLINE_ROOT:-$ROOT/source/offline}"
OFFLINE="$OFFLINE_ROOT/native"
WORK="${FFBE_WORK_DIR:-$ROOT/work}"
RELEASE="${FFBE_RELEASE_DIR:-$ROOT/release}"
REPACK="${FFBE_REPACK_DIR:-$ROOT/release_repack}"

# Prefer an explicit PYTHON, then the project virtualenv, then python3/python.
if [[ -z "${PYTHON:-}" ]]; then
    if [[ -x "$ROOT/.venv/bin/python" ]]; then
        PYTHON="$ROOT/.venv/bin/python"
    elif command -v python3 >/dev/null 2>&1; then
        PYTHON="python3"
    else
        PYTHON="python"
    fi
fi

ACTION=""
CHANNEL="official"
NO_FETCH_LATEST=0
DROP_RATE_MULT="-1"
DROP_COUNT_MULT="-1"
LAPIS_MULT="-1"
NEXT_REVISION=0

usage() {
    cat <<'EOF'
FFBE Offline localization - cross-platform (Linux/macOS) entry point.
Mirrors build_all.ps1: same steps, same defaults, same output layout.

Usage:
  ./build_all.sh                      # interactive menu
  ./build_all.sh 0                    # full build (steps 1-9)
  ./build_all.sh 7 --drop-rate-mult 2 --drop-count-mult 5 --lapis-mult 1
  ./build_all.sh 8
  ./build_all.sh a                    # patch + sign APK
  ./build_all.sh s                    # localization coverage report
  ./build_all.sh c                    # clean work/ and release_repack/

Flags:
  --action N              Same as the positional action (0-9, a, s, c)
  --channel official|beta Manifest channel (default: official)
  --no-fetch-latest       Use the local release/latest.json without network fetch
  --drop-rate-mult N      Battle drop rate multiplier (default: 10)
  --drop-count-mult N     Drop count / Gil / EXP multiplier (default: 10)
  --lapis-mult N          Mission challenge Lapis multiplier (default: 10)
  -h, --help              Show this help
EOF
}

die() {
    echo "[error] $*" >&2
    exit 1
}

require_python() {
    command -v "$PYTHON" >/dev/null 2>&1 || die "Python not found: $PYTHON"
    "$PYTHON" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' \
        || die "Python 3.10+ is required (current: $("$PYTHON" --version 2>&1))"
}

# Validate positive numeric multiplier values (accepts 1, 2.5, 10).
is_pos_number() {
    [[ "$1" =~ ^[0-9]+([.][0-9]+)?$ ]] && awk -v n="$1" 'BEGIN { exit !(n > 0) }'
}

latest_apk() {
    local apk=""
    apk="$("$PYTHON" - "$ROOT/source/apk" <<'PY'
import pathlib, sys
apks = [p for p in pathlib.Path(sys.argv[1]).glob("*.apk") if p.is_file()]
print(max(apks, key=lambda p: p.stat().st_mtime) if apks else "")
PY
)"
    if [[ -z "$apk" ]]; then
        die "No APK found in $ROOT/source/apk (run step 1 first, or place the official APK there)"
    fi
    echo "$apk"
}

# Read the revision of an existing release_repack/latest.json and bump it.
read_next_revision() {
    local manifest="$REPACK/latest.json"
    [[ -f "$manifest" ]] || return 0
    local rev=""
    rev="$("$PYTHON" - "$manifest" <<'PY' 2>/dev/null || true
import json, sys
try:
    print(int(json.load(open(sys.argv[1], encoding="utf-8")).get("revision", 0)))
except Exception:
    print(0)
PY
)"
    if [[ -n "$rev" && "$rev" =~ ^[0-9]+$ ]] && (( rev + 1 > NEXT_REVISION )); then
        NEXT_REVISION=$((rev + 1))
    fi
}

clear_repack_data() {
    mkdir -p "$REPACK"
    read_next_revision
    rm -f "$REPACK"/data_*.zip "$REPACK"/exvius-repack-*.zip "$REPACK"/latest.json
}

run_py() {
    ( cd "$SCRIPT_DIR" && "$PYTHON" "$@" )
}

step1() {
    echo
    echo "=== [1] Sync release manifest (channel=$CHANNEL) ==="
    local args=(sync_release.py --release "$RELEASE" --apk-dir "$ROOT/source/apk" --channel "$CHANNEL" --download)
    if (( NO_FETCH_LATEST == 0 )); then
        args+=(--fetch-latest)
    fi
    run_py "${args[@]}"
}

step2() {
    echo
    echo "=== [2] Extract archived GL localization assets ==="
    run_py extract_archive.py --zip "$ARCHIVE_ZIP" --out "$ARCHIVE"
}

step3() {
    echo
    echo "=== [3] Extract clean official offline baseline ==="
    run_py extract_clean_offline.py --release "$RELEASE" --out "$OFFLINE_ROOT"
}

step4() {
    local apk="$1"
    echo
    echo "=== [4] Generate localized system text tables ==="
    run_py make_zh_patch.py \
        --apk "$apk" \
        --en "$OFFLINE/localized_texts/en" \
        --zh "$ARCHIVE/localized_texts/zh" \
        --out "$WORK"
}

step5() {
    echo
    echo "=== [5] Sync localized UI images ==="
    run_py sync_sd_cpk.py \
        --en-sd "$OFFLINE/en/sd" \
        --zh-sd "$ARCHIVE/zh/sd" \
        --out "$WORK/en/sd" \
        --en-cpk-extract "$OFFLINE_ROOT/static/cpk_extract/en" \
        --out-cpk-extract "$WORK/cpk_extract/en" \
        --release-dir "$RELEASE" \
        --out-gacha-community "$WORK/gacha_community"
}

resolve_multipliers() {
    RATE_MULT="$DROP_RATE_MULT"
    COUNT_MULT="$DROP_COUNT_MULT"
    LAPIS_VALUE="$LAPIS_MULT"

    if is_pos_number "$RATE_MULT" && is_pos_number "$COUNT_MULT" && is_pos_number "$LAPIS_VALUE"; then
        return 0
    fi

    if [[ -n "$ACTION" ]]; then
        is_pos_number "$RATE_MULT"  || RATE_MULT=10
        is_pos_number "$COUNT_MULT" || COUNT_MULT=10
        is_pos_number "$LAPIS_VALUE" || LAPIS_VALUE=10
        return 0
    fi

    local input
    RATE_MULT=10
    read -r -p "Battle drop rate multiplier (Enter = 10x, 1 = vanilla): " input || true
    if [[ -n "${input// }" ]] && is_pos_number "${input// }"; then RATE_MULT="${input// }"; fi

    COUNT_MULT=10
    read -r -p "Drop count / Gil / EXP multiplier (Enter = 10x, 1 = vanilla): " input || true
    if [[ -n "${input// }" ]] && is_pos_number "${input// }"; then COUNT_MULT="${input// }"; fi

    LAPIS_VALUE=10
    read -r -p "Mission challenge Lapis multiplier (Enter = 10x, 1 = vanilla): " input || true
    if [[ -n "${input// }" ]] && is_pos_number "${input// }"; then LAPIS_VALUE="${input// }"; fi
}

step6() {
    echo
    echo "=== [6] Localize story and town dialogue CPKs ==="
    run_py patch_event_cpk.py \
        --src    "$OFFLINE/common_lang" \
        --zh-src "$ARCHIVE/common_lang" \
        --out    "$WORK/common_lang"
}

step7() {
    echo
    echo "=== [7] Localize extra assets and apply multipliers ==="
    resolve_multipliers
    echo "Multipliers: drop rate ${RATE_MULT}x | drop count/Gil/EXP ${COUNT_MULT}x | Lapis ${LAPIS_VALUE}x"
    run_py patch_extras.py \
        --offline-root    "$OFFLINE_ROOT" \
        --work            "$WORK" \
        --zh-sd           "$ARCHIVE/zh/sd" \
        --drop-rate-mult  "$RATE_MULT" \
        --drop-count-mult "$COUNT_MULT" \
        --lapis-mult      "$LAPIS_VALUE"
}

step8() {
    echo
    echo "=== [8] Repack deduplicated offline data packs ==="
    clear_repack_data
    run_py repack_all_clean.py \
        --src          "$RELEASE" \
        --work-out     "$WORK" \
        --out          "$REPACK" \
        --min-revision "$NEXT_REVISION"
    echo
    echo "Repacked output: $REPACK"
}

step9() {
    echo
    echo "=== [9] Export save-editor name dictionary ==="
    run_py export_names_json.py --work "$WORK/localized_texts/en"
}

step_a() {
    local apk="$1"
    echo
    echo "=== [a] Patch and sign the offline APK ==="
    run_py patch_apk.py --apk "$apk" --work "$WORK"
}

step_stats() {
    echo
    echo "=== [s] Localization coverage report ==="
    run_py stat_zh_coverage.py --en "$OFFLINE/localized_texts/en" --work "$WORK/localized_texts/en"
}

clean_all() {
    echo
    echo "=== [c] Clean work/ and release_repack/ ==="
    rm -rf "$WORK" "$REPACK"
    echo "Cleaned work/ and release_repack/."
}

run_action() {
    local choice="$1"
    case "$choice" in
        0)
            local apk
            apk="$(latest_apk)"
            echo "Using APK for manifest extraction: $apk"

            echo
            echo "=== [c] Clean work/ and stale repack data (patched APK is kept) ==="
            rm -rf "$WORK"
            clear_repack_data

            step1
            step2
            step3
            step4 "$apk"
            step5
            step6
            step7
            step8
            step9

            local stem expected
            stem="$(basename "$apk" .apk)"
            expected="$REPACK/${stem}-zh-patched.apk"
            if [[ ! -f "$expected" ]]; then
                echo "[notice] $expected not found. Run './build_all.sh a' once for this APK version." >&2
            fi
            echo
            echo "=== Full build complete (steps 1-9) ==="
            ;;
        1) step1 ;;
        2) step2 ;;
        3) step3 ;;
        4) step4 "$(latest_apk)" ;;
        5) step5 ;;
        6) step6 ;;
        7) step7 ;;
        8) step8 ;;
        9) step9 ;;
        a|A) step_a "$(latest_apk)" ;;
        s|S) step_stats ;;
        c|C) clean_all ;;
        q|Q) return 2 ;;
        *)
            echo "[error] Invalid option: $choice (expected 0-9, a, s, c or q)" >&2
            return 1
            ;;
    esac
}

print_menu() {
    echo
    echo "============== FFBE Localization Build =============="
    echo "  0. Full build                  (clean + steps 1-9)"
    echo "  [Asset preparation]"
    echo "  1. Sync release manifest       (sync_release.py)"
    echo "  2. Extract GL archive assets   (extract_archive.py)"
    echo "  3. Extract clean offline base  (extract_clean_offline.py)"
    echo "  [Localization]"
    echo "  4. Generate system text tables (make_zh_patch.py)"
    echo "  5. Sync localized UI images    (sync_sd_cpk.py)"
    echo "  6. Localize story/town CPKs    (patch_event_cpk.py)"
    echo "  7. Extra assets + multipliers  (patch_extras.py)"
    echo "  [Packaging]"
    echo "  8. Repack data packs           (repack_all_clean.py)"
    echo "  9. Export save editor names    (export_names_json.py)"
    echo "  a. Patch and sign APK          (patch_apk.py)"
    echo "  [Maintenance]"
    echo "  s. Localization coverage       (stat_zh_coverage.py)"
    echo "  c. Clean work/ + release_repack/"
    echo "  q. Quit"
    echo "====================================================="
}

# ---- Argument parsing -------------------------------------------------------
POSITIONAL=()
while (( $# > 0 )); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --action) ACTION="${2:-}"; shift 2 ;;
        --channel)
            CHANNEL="${2:-}"
            [[ "$CHANNEL" == "official" || "$CHANNEL" == "beta" ]] || die "--channel must be 'official' or 'beta'"
            shift 2 ;;
        --no-fetch-latest) NO_FETCH_LATEST=1; shift ;;
        --drop-rate-mult) DROP_RATE_MULT="${2:-}"; shift 2 ;;
        --drop-count-mult) DROP_COUNT_MULT="${2:-}"; shift 2 ;;
        --lapis-mult) LAPIS_MULT="${2:-}"; shift 2 ;;
        -*) die "Unknown option: $1 (see --help)" ;;
        *) POSITIONAL+=("$1"); shift ;;
    esac
done

if [[ -z "$ACTION" && ${#POSITIONAL[@]} -gt 0 ]]; then
    ACTION="${POSITIONAL[0]}"
fi

require_python

if [[ -n "$ACTION" ]]; then
    status=0
    run_action "$ACTION" || status=$?
    if (( status == 2 )); then
        exit 0
    fi
    exit "$status"
fi

while true; do
    print_menu
    read -r -p "Select an option: " selection || exit 0
    if [[ "${selection,,}" == "q" ]]; then
        break
    fi
    run_action "$selection" || true
done
