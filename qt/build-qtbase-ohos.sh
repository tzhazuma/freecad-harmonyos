#!/usr/bin/env bash
# Build qtbase 6.8.3 for OpenHarmony (aarch64-unknown-linux-ohos, musl, OHOS NDK Clang 15)
# with the `ohos` QPA platform plugin.
#
# Two-stage build (standard Qt 6 cross compilation):
#   stage 1: host build (x86_64 Linux) of qtbase Core+Gui and host tools (moc, rcc, qmake,
#            qvkgen, qtpaths, cmake_automoc_parser) installed into $HOST_PREFIX
#   stage 2: cross build for aarch64-unknown-linux-ohos with -DQT_HOST_PATH=$HOST_PREFIX
#
# Usage:
#   OHOS_NDK_ROOT=/path/to/ohos/native scripts/build-qtbase-ohos.sh [options]
#
# Options:
#   --work DIR           Work directory (default: <repo>/.work)
#   --src DIR            qtbase source dir (default: <work>/qtbase)
#   --jobs N             Parallel build jobs (default: nproc)
#   --stage NAME         fetch | host | cross | all (default: all)
#   --reuse-src          Do not re-fetch a missing source tree; reuse it if the patch is applied
#   --enable-widgets     Also build QtWidgets in the cross build (default: off)
#   --ccache PATH        ccache binary to use as compiler launcher (optional)
#
# Environment:
#   OHOS_NDK_ROOT        Directory containing llvm/ and sysroot/ (required for cross stage)
#   QT_SRC_TARBALL       Optional local qtbase 6.8.3 source tarball
#   QT_SRC_URL           Optional source tarball URL (default: GitHub tag v6.8.3 archive)
#   QT_SRC_SHA256        Optional expected sha256 of QT_SRC_URL
#   CROSS_CONFIGURE_EXTRA  Extra CMake arguments appended after `--` in the cross configure
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="$REPO_ROOT/.work"
SRC_DIR=""
JOBS="$(nproc 2>/dev/null || echo 4)"
STAGE="all"
REUSE_SRC=0
ENABLE_WIDGETS=0
CCACHE_BIN=""
PATCH_FILE="$REPO_ROOT/patches/qtbase-6.8.3-ohos.patch"
TOOLCHAIN_FILE="$REPO_ROOT/toolchains/ohos-aarch64-toolchain.cmake"

# Upstream qtbase v6.8.3:
#   annotated tag object : 4606ef4436469d631d8f15f5a312c9af206ecc43
#   commit               : c07c2d5a527a644d36e7853d55132ae38921682f
#   official tar.xz md5  : 540e9665dbfd9a2cf98e6e4b4aa4bb98 (qtbase-everywhere-src-6.8.3.tar.xz)
#   GitHub tag tarball   : sha256 cea5c8f2c20d9cbd684f8a402721e63b87a2886e906f6ec7e0f7e1ff69c83206
DEFAULT_SRC_URL="https://github.com/qt/qtbase/archive/refs/tags/v6.8.3.tar.gz"
DEFAULT_SRC_SHA256="cea5c8f2c20d9cbd684f8a402721e63b87a2886e906f6ec7e0f7e1ff69c83206"
QT_SRC_URL="${QT_SRC_URL:-$DEFAULT_SRC_URL}"
QT_SRC_SHA256="${QT_SRC_SHA256:-$DEFAULT_SRC_SHA256}"

log() { printf '\n=== %s ===\n' "$*" >&2; }

# Sanitize environment: WSL appends Windows PATH entries (/mnt/c/...) that make CMake's
# find_package() search crawl through thousands of unrelated paths. Keep Linux entries only.
CLEAN_PATH=""
IFS=':' read -ra _qt_path_entries <<< "$PATH"
for _entry in "${_qt_path_entries[@]}"; do
    case "$_entry" in
        /mnt/[a-zA-Z]*) continue ;;
        "") continue ;;
    esac
    CLEAN_PATH="${CLEAN_PATH:+$CLEAN_PATH:}$_entry"
done
export PATH="$CLEAN_PATH"
unset CMAKE_PREFIX_PATH CMAKE_INCLUDE_PATH CMAKE_LIBRARY_PATH CMAKE_FRAMEWORK_PATH 2>/dev/null || true

while [[ $# -gt 0 ]]; do
    case "$1" in
        --work) WORK_DIR="$2"; shift 2 ;;
        --src) SRC_DIR="$2"; shift 2 ;;
        --jobs) JOBS="$2"; shift 2 ;;
        --stage) STAGE="$2"; shift 2 ;;
        --reuse-src) REUSE_SRC=1; shift ;;
        --enable-widgets) ENABLE_WIDGETS=1; shift ;;
        --ccache) CCACHE_BIN="$2"; shift 2 ;;
        -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

WORK_DIR="$(mkdir -p "$WORK_DIR" && cd "$WORK_DIR" && pwd)"
SRC_DIR="${SRC_DIR:-$WORK_DIR/qtbase}"
HOST_PREFIX="$WORK_DIR/host"
CROSS_PREFIX="$WORK_DIR/ohos"
HOST_BUILD="$WORK_DIR/build-host"
CROSS_BUILD="$WORK_DIR/build-cross"
SRC_CACHE="$WORK_DIR/src-cache"
mkdir -p "$SRC_CACHE"

if [[ -z "$CCACHE_BIN" ]] && command -v ccache >/dev/null 2>&1; then
    CCACHE_BIN="$(command -v ccache)"
fi
LAUNCHER_ARGS=()
if [[ -n "$CCACHE_BIN" ]]; then
    LAUNCHER_ARGS=(
        "-DCMAKE_C_COMPILER_LAUNCHER=$CCACHE_BIN"
        "-DCMAKE_CXX_COMPILER_LAUNCHER=$CCACHE_BIN"
    )
    echo "Using ccache: $CCACHE_BIN" >&2
fi

# Apply a patch to $SRC_DIR with git apply, isolated from any enclosing git work tree.
# (In CI $WORK_DIR lives inside the checked-out repository; plain `git apply` would then
# resolve patch paths relative to the enclosing repository root instead of qtbase.)
git_apply_isolated() {
    local extra=("$@")
    (cd "$SRC_DIR" && GIT_CEILING_DIRECTORIES="$(dirname "$SRC_DIR")" \
        git apply "${extra[@]}" "$PATCH_FILE")
}

patch_is_applied() {
    [[ -f "$SRC_DIR/src/plugins/platforms/ohos/qohosintegration.cpp" \
        && -f "$SRC_DIR/mkspecs/linux-ohos-clang/qmake.conf" ]]
}

fetch_src() {
    if [[ -f "$SRC_DIR/.tag" ]] && patch_is_applied; then
        log "Source already prepared (qtbase $(cat "$SRC_DIR/.tag") + OHOS patch) at $SRC_DIR"
        return
    fi
    if [[ $REUSE_SRC -eq 1 && ! -f "$SRC_DIR/.tag" ]]; then
        echo "--reuse-src given but no qtbase source found at $SRC_DIR" >&2
        exit 1
    fi

    if [[ ! -f "$SRC_DIR/.tag" ]]; then
        local tarball="${QT_SRC_TARBALL:-$SRC_CACHE/qtbase-v6.8.3.tar.gz}"
        if [[ ! -f "$tarball" ]]; then
            log "Downloading qtbase 6.8.3 from $QT_SRC_URL"
            local ok=0
            for attempt in 1 2 3 4; do
                if curl -fL --retry 3 --connect-timeout 20 -o "$tarball.part" "$QT_SRC_URL"; then
                    mv "$tarball.part" "$tarball"; ok=1; break
                fi
                echo "download attempt $attempt failed, retrying..." >&2
                sleep 5
            done
            [[ $ok -eq 1 ]] || { echo "Failed to download $QT_SRC_URL" >&2; exit 1; }
        fi
        if [[ -n "$QT_SRC_SHA256" ]]; then
            local got
            got="$(sha256sum "$tarball" | awk '{print $1}')"
            if [[ "$got" != "$QT_SRC_SHA256" ]]; then
                echo "sha256 mismatch for $tarball: got $got expected $QT_SRC_SHA256" >&2
                exit 1
            fi
            echo "Source tarball sha256 verified: $got" >&2
        fi

        log "Extracting qtbase source to $SRC_DIR"
        local tmp_extract="$WORK_DIR/src-extract"
        rm -rf "$tmp_extract" "$SRC_DIR"
        mkdir -p "$tmp_extract"
        tar -xzf "$tarball" -C "$tmp_extract"
        local top
        top="$(find "$tmp_extract" -mindepth 1 -maxdepth 1 -type d | head -1)"
        [[ -n "$top" ]] || { echo "could not find extracted qtbase dir" >&2; exit 1; }
        mv "$top" "$SRC_DIR"
        rmdir "$tmp_extract"
        echo "qtbase source commit/tag: $(cat "$SRC_DIR/.tag" 2>/dev/null || echo unknown)" >&2
    fi

    if patch_is_applied; then
        echo "OHOS patch already applied in $SRC_DIR" >&2
        return
    fi

    log "Applying patch $PATCH_FILE"
    if git_apply_isolated --check >/dev/null 2>&1; then
        git_apply_isolated
    elif command -v patch >/dev/null 2>&1; then
        log "git apply --check failed; falling back to patch -p1"
        (cd "$SRC_DIR" && patch -p1 --forward --batch < "$PATCH_FILE")
    else
        echo "ERROR: could not apply $PATCH_FILE to $SRC_DIR" >&2
        exit 1
    fi
    if ! patch_is_applied; then
        echo "ERROR: patch application did not produce expected files in $SRC_DIR" >&2
        exit 1
    fi
    echo "Patch applied and verified." >&2
}

configure_host() {
    log "Stage 1: configuring host qtbase (Core+Gui+tools) -> $HOST_PREFIX"
    rm -rf "$HOST_BUILD"
    mkdir -p "$HOST_BUILD"
    (
        cd "$HOST_BUILD"
        "$SRC_DIR/configure" \
            -prefix "$HOST_PREFIX" \
            -release -opensource -confirm-license \
            -no-dbus -no-openssl \
            -no-feature-network -no-feature-sql -no-feature-xml \
            -no-widgets -no-feature-testlib -no-feature-printsupport \
            -no-opengl -no-feature-egl -no-feature-vulkan -no-xcb \
            -no-feature-fontconfig -no-feature-glib \
            -nomake examples -nomake tests \
            -- "${LAUNCHER_ARGS[@]}"
        # Build and install: installs Qt6Core/Qt6Gui and the host tools (moc, rcc, qmake,
        # qvkgen, qtpaths, cmake_automoc_parser -> Qt6CoreTools/Qt6GuiTools cmake packages)
        cmake --build . --parallel "$JOBS"
        cmake --install .
    )
    echo "Host install at $HOST_PREFIX" >&2
}

configure_cross() {
    : "${OHOS_NDK_ROOT:?OHOS_NDK_ROOT must point to the OpenHarmony NDK directory containing llvm/ and sysroot/}"
    export OHOS_NDK_ROOT
    log "Stage 2: configuring cross qtbase for aarch64-unknown-linux-ohos -> $CROSS_PREFIX"

    local widgets_flag="-no-widgets"
    [[ $ENABLE_WIDGETS -eq 1 ]] && widgets_flag=""

    rm -rf "$CROSS_BUILD"
    mkdir -p "$CROSS_BUILD"
    (
        cd "$CROSS_BUILD"
        # shellcheck disable=SC2086
        "$SRC_DIR/configure" \
            -prefix "$CROSS_PREFIX" \
            -release -opensource -confirm-license \
            -xplatform linux-ohos-clang \
            -qt-host-path "$HOST_PREFIX" \
            -qpa ohos \
            -opengl es2 \
            -no-dbus -no-openssl \
            -no-feature-sql \
            $widgets_flag -no-feature-testlib -no-feature-printsupport \
            -no-feature-eglfs -no-feature-linuxfb \
            -no-xcb -no-feature-vulkan \
            -no-feature-fontconfig -no-feature-glib \
            -no-feature-icu -no-feature-cups -no-feature-libinput \
            -no-feature-tslib -no-feature-mtdev \
            -nomake examples -nomake tests \
            -- -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_FILE" \
               "${LAUNCHER_ARGS[@]}" ${CROSS_CONFIGURE_EXTRA:-}
        cmake --build . --parallel "$JOBS"
        cmake --install .
    )
    echo "Cross install at $CROSS_PREFIX" >&2
}

case "$STAGE" in
    fetch) fetch_src ;;
    host)  fetch_src; configure_host ;;
    cross) fetch_src; configure_cross ;;
    all)   fetch_src; configure_host; configure_cross ;;
    *) echo "Unknown stage: $STAGE" >&2; exit 2 ;;
esac

log "Done ($STAGE)"
