#!/usr/bin/env bash
# Cross-build every native dependency FreeCAD 26.3 (non-GUI Base + App + Part/OCCT) needs
# on OpenHarmony 5.0 (API 12) aarch64 musl, on a GitHub Actions runner:
#
#   Qt 6.8.3 (Core/Concurrent/Network/Xml + host tools)  [tzhazuma/qt6-openharmony recipe]
#   FreeType 2.13.3, HarfBuzz 10.0.1 (static)
#   OpenCASCADE 7.9.3 (shared, TKRWMesh/DataExchange/Modeling on, Visualization off)
#   ICU 74.2 (static, host tools + cross)
#   Boost 1.86.0, Xerces-C 3.3.0, yaml-cpp 0.8.0, Eigen 3.4.0 (static / headers)
#   CPython 3.11.9 (static libpython3.11.a -fPIC + stdlib zip + host build python)
#
# Usage: build-deps-ohos.sh <stage> [stage...]
#   stages: qt freetype harfbuzz occt icu boost xerces yamlcpp eigen python package
#
# Layout (identical path in both CI workflows so absolute paths embedded in .cmake
# packages stay valid when the tarball is extracted in another job):
#   $WORK/deps/ohos            cross-built target prefix (include/, lib/, ...)
#   $WORK/deps/host/py311      host python 3.11.9 (configure-time interpreter)
#   $WORK/deps/qtwork/host     host Qt 6.8.3 tools (moc, rcc, ...)  -> QT_HOST_PATH
#   $WORK/deps/qtwork/ohos     cross Qt 6.8.3 (Core/Concurrent/Network/Xml/Gui)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${WORK:-$REPO_ROOT/work}"
TC_ROOT="${TC_ROOT:-$REPO_ROOT/.ohos-toolchain}"
NDK="$TC_ROOT/ohos-sdk/12/native"
LLVM="$NDK/llvm/bin"
DEPS="$WORK/deps"
PREFIX="$DEPS/ohos"
HOST="$DEPS/host"
DL="$WORK/dl"
SRC="$WORK/src"
BUILD="$WORK/build"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"
CMAKE_BIN="$(command -v cmake)"
TOOLCHAIN="$REPO_ROOT/cmake/ohos-aarch64-toolchain.cmake"

export OHOS_NDK_ROOT="$NDK"
export OHOS_DEPS_PREFIX="$PREFIX"
export PATH="$LLVM:$PATH"
export CMAKE_MAKE_PROGRAM="$(command -v ninja)"
mkdir -p "$PREFIX" "$HOST" "$DL" "$SRC" "$BUILD" "$WORK"

CC_BIN="$LLVM/aarch64-unknown-linux-ohos-clang"
CXX_BIN="$LLVM/aarch64-unknown-linux-ohos-clang++"
LAUNCHER=()
if command -v ccache >/dev/null 2>&1; then
    LAUNCHER=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache)
fi

log() { printf '\n=== %s ===\n' "$*"; }
tail_log() { echo "---- tail $1 (last ${2:-60} lines) ----"; tail -n "${2:-60}" "$1" || true; echo "----"; }
die_log() { echo "STAGE FAILED: $1"; echo "---- errors in $2 ----"; grep -a -E "error:|fatal error|FAILED:|undefined symbol|ld.lld|***" "$2" 2>/dev/null | head -25 || true; echo "---- tail $2 ----"; tail -n "${3:-60}" "$2" || true; exit 1; }

fetch() { # url dest
    local url="$1" dest="$2"
    [ -f "$dest" ] && [ -s "$dest" ] && return 0
    for a in 1 2 3 4; do
        if curl -fL --retry 3 --connect-timeout 20 --max-time 900 -o "$dest.part" "$url"; then
            mv "$dest.part" "$dest"; return 0
        fi
        echo "download attempt $a failed: $url"; sleep 4
    done
    echo "DOWNLOAD FAILED: $url"; exit 1
}

# ── Qt 6.8.3 (Core/Concurrent/Network/Xml) + host tools ─────────────────────
stage_qt() {
    if [ -f "$DEPS/qtwork/ohos/lib/libQt6Core.so.6.8.3" ] && [ -f "$DEPS/qtwork/ohos/lib/libQt6Xml.so.6.8.3" ] && ( [ -f "$DEPS/qtwork/host/libexec/moc" ] || [ -f "$DEPS/qtwork/host/bin/moc" ] ); then
        echo "== [qt] already built, skipping =="; return 0
    fi
    log "Qt 6.8.3 host + OHOS cross (Core/Concurrent/Network/Xml/Gui)"
    local qtwork="$DEPS/qtwork"
    mkdir -p "$qtwork"
    local args=(--work "$qtwork" --jobs "$JOBS" --stage all)
    if command -v ccache >/dev/null 2>&1; then args+=(--ccache "$(command -v ccache)"); fi
    OHOS_NDK_ROOT="$NDK" bash "$REPO_ROOT/qt/build-qtbase-ohos.sh" "${args[@]}" \
        > "$WORK/log-qt.txt" 2>&1 || die_log "qt" "$WORK/log-qt.txt" 80
    rm -rf "$qtwork/build-host" "$qtwork/build-cross" "$qtwork/src-cache"
    ls "$qtwork/ohos/lib"/libQt6*.so.6.8.3 | xargs -n1 basename
    ls "$qtwork/host/bin" | head -12
}

# ── FreeType 2.13.3 (static) ────────────────────────────────────────────────
stage_freetype() {
    if [ -f "$PREFIX/lib/libfreetype.a" ]; then echo "== [freetype] already installed, skipping =="; return 0; fi
    log "FreeType 2.13.3 (static PIC)"
    fetch "https://download.savannah.gnu.org/releases/freetype/freetype-2.13.3.tar.gz" "$DL/freetype.tar.gz"
    [ -d "$SRC/freetype-2.13.3" ] || tar -xzf "$DL/freetype.tar.gz" -C "$SRC"
    "$CMAKE_BIN" -G Ninja -S "$SRC/freetype-2.13.3" -B "$BUILD/freetype" \
        -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DBUILD_SHARED_LIBS=OFF \
        -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON -DFT_DISABLE_BZIP2=ON \
        -DFT_DISABLE_PNG=ON -DFT_DISABLE_ZLIB=ON "${LAUNCHER[@]}" \
        > "$WORK/log-freetype-conf.txt" 2>&1 || die_log "freetype-conf" "$WORK/log-freetype-conf.txt"
    "$CMAKE_BIN" --build "$BUILD/freetype" --target install -j"$JOBS" \
        > "$WORK/log-freetype-make.txt" 2>&1 || die_log "freetype-make" "$WORK/log-freetype-make.txt"
    rm -rf "$BUILD/freetype"; ls -la "$PREFIX/lib/libfreetype.a"
}

# ── HarfBuzz 10.0.1 (static, freetype only) ─────────────────────────────────
stage_harfbuzz() {
    if [ -f "$PREFIX/lib/libharfbuzz.a" ]; then echo "== [harfbuzz] already installed, skipping =="; return 0; fi
    log "HarfBuzz 10.0.1 (static PIC)"
    fetch "https://github.com/harfbuzz/harfbuzz/releases/download/10.0.1/harfbuzz-10.0.1.tar.xz" "$DL/harfbuzz.tar.xz"
    [ -d "$SRC/harfbuzz-10.0.1" ] || tar -xJf "$DL/harfbuzz.tar.xz" -C "$SRC"
    "$CMAKE_BIN" -G Ninja -S "$SRC/harfbuzz-10.0.1" -B "$BUILD/harfbuzz" \
        -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DBUILD_SHARED_LIBS=OFF \
        -DHB_HAVE_FREETYPE=ON -DHB_HAVE_GLIB=OFF -DHB_HAVE_ICU=OFF -DHB_HAVE_GRAPHITE2=OFF \
        -DHB_HAVE_CAIRO=OFF -DHB_HAVE_CORETEXT=OFF \
        -DFREETYPE_LIBRARY="$PREFIX/lib/libfreetype.a" -DFREETYPE_INCLUDE_DIRS="$PREFIX/include/freetype2" \
        -DCMAKE_PREFIX_PATH="$PREFIX" "${LAUNCHER[@]}" \
        > "$WORK/log-harfbuzz-conf.txt" 2>&1 || die_log "harfbuzz-conf" "$WORK/log-harfbuzz-conf.txt"
    "$CMAKE_BIN" --build "$BUILD/harfbuzz" --target install -j"$JOBS" \
        > "$WORK/log-harfbuzz-make.txt" 2>&1 || die_log "harfbuzz-make" "$WORK/log-harfbuzz-make.txt"
    rm -rf "$BUILD/harfbuzz"; ls -la "$PREFIX/lib/libharfbuzz.a"
}

# ── OpenCASCADE 7.9.3 (shared; Visualization/Draw off) ──────────────────────
stage_occt() {
    if [ -f "$PREFIX/lib/libTKBRep.so" ]; then echo "== [occt] already installed, skipping =="; return 0; fi
    log "OpenCASCADE 7.9.3 (shared; GL renderer toolkits dropped, Freetype off, DataExchange on)"
    fetch "https://github.com/Open-Cascade-SAS/OCCT/archive/refs/tags/V7_9_3.tar.gz" "$DL/occt.tar.gz"
    [ -d "$SRC/OCCT-7_9_3" ] || tar -xzf "$DL/occt.tar.gz" -C "$SRC"
    # DataExchange (TKDESTEP -> TKXCAF) pulls TKService+TKV3d out of the Visualization module, so
    # the module cannot simply be disabled. Keep only those two platform-independent toolkits and
    # drop the GL/GLES/VTK/D3D renderers (TKOpenGl, TKOpenGles, TKMeshVS, TKIVtk, TKD3DHost),
    # which need desktop GL/X11/VTK that OpenHarmony does not provide.
    python3 "$REPO_ROOT/scripts/patch_occt.py" "$SRC/OCCT-7_9_3"
    "$CMAKE_BIN" -G Ninja -S "$SRC/OCCT-7_9_3" -B "$BUILD/occt" \
        -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
        -DBUILD_LIBRARY_TYPE=Shared \
        -DUSE_XLIB=OFF -DUSE_OPENGL=OFF -DUSE_GLES2=OFF \
        -DBUILD_MODULE_Draw=OFF \
        -DBUILD_DOC_Overview=OFF -DBUILD_SAMPLES_QT=OFF \
        -DUSE_FREETYPE=OFF \
        -DUSE_TK=OFF -DUSE_TCL=OFF -DUSE_FREEIMAGE=OFF -DUSE_TBB=OFF -DUSE_VTK=OFF \
        -DUSE_RAPIDJSON=OFF -DUSE_OPENVR=OFF -DUSE_DRACO=OFF -DUSE_FFMPEG=OFF \
        "${LAUNCHER[@]}" > "$WORK/log-occt-conf.txt" 2>&1 || die_log "occt-conf" "$WORK/log-occt-conf.txt" 80
    "$CMAKE_BIN" --build "$BUILD/occt" --target install -j"$JOBS" \
        > "$WORK/log-occt-make.txt" 2>&1 || die_log "occt-make" "$WORK/log-occt-make.txt" 80
    rm -rf "$BUILD/occt"
    echo "OCCT .so count: $(ls "$PREFIX"/lib/libTK*.so | wc -l)"
    ls "$PREFIX"/lib/libTK*.so | xargs -r -n1 basename | tr '\n' ' '; echo
}

# ── ICU 74.2 (static; host tools for cross data) ────────────────────────────
stage_icu() {
    if [ -f "$PREFIX/lib/libicuuc.a" ] && [ -f "$PREFIX/lib/libicui18n.a" ]; then
        echo "== [icu] already installed, skipping =="; return 0
    fi
    log "ICU 74.2 (host tools + OHOS cross, static)"
    if [ ! -d "$SRC/icu/source" ]; then
        fetch "https://github.com/unicode-org/icu/releases/download/release-74-2/icu4c-74_2-src.tgz" "$DL/icu4c.tgz"
        mkdir -p "$SRC/icu"; tar -xzf "$DL/icu4c.tgz" -C "$SRC/icu" --strip-components=1
    fi
    local hostpfx="$HOST/icu-host" hostbuild="$BUILD/icu-host" xbuild="$BUILD/icu-x"
    if [ ! -x "$hostpfx/bin/genccode" ]; then
        rm -rf "$hostbuild"; mkdir -p "$hostbuild"
        ( cd "$hostbuild" && env -u CC -u CXX -u CFLAGS -u CXXFLAGS -u LDFLAGS \
            "$SRC/icu/source/configure" --prefix="$hostpfx" --disable-samples --disable-tests \
            > "$WORK/log-icu-host-conf.txt" 2>&1 ) || die_log "icu-host-conf" "$WORK/log-icu-host-conf.txt" 80
        ( cd "$hostbuild" && env -u CC -u CXX -u CFLAGS -u CXXFLAGS -u LDFLAGS \
            make -j"$JOBS" > "$WORK/log-icu-host-make.txt" 2>&1 ) || die_log "icu-host-make" "$WORK/log-icu-host-make.txt" 80
        ( cd "$hostbuild" && env -u CC -u CXX -u CFLAGS -u CXXFLAGS -u LDFLAGS \
            make install > "$WORK/log-icu-host-install.txt" 2>&1 ) || die_log "icu-host-install" "$WORK/log-icu-host-install.txt"
    fi
    rm -rf "$xbuild"; mkdir -p "$xbuild"
    ( cd "$xbuild" && env AR="$LLVM/llvm-ar" RANLIB="$LLVM/llvm-ranlib" STRIP="$LLVM/llvm-strip" \
        CC="$CC_BIN" CXX="$CXX_BIN" CFLAGS="-O2 -fPIC -fno-lto" CXXFLAGS="-O2 -fPIC -fno-lto" \
        LDFLAGS="-Wl,-z,max-page-size=16384" \
        "$SRC/icu/source/configure" --host=aarch64-unknown-linux-musl --build=x86_64-pc-linux-gnu \
          --with-cross-build="$hostbuild" --prefix="$PREFIX" \
          --enable-static --disable-shared --disable-samples --disable-tests \
          --disable-extras --disable-layout --disable-icuio --disable-tools --disable-dyload \
          > "$WORK/log-icu-x-conf.txt" 2>&1 ) || die_log "icu-x-conf" "$WORK/log-icu-x-conf.txt" 80
    ( cd "$xbuild" && make -j"$JOBS" > "$WORK/log-icu-x-make.txt" 2>&1 ) || die_log "icu-x-make" "$WORK/log-icu-x-make.txt" 80
    ( cd "$xbuild" && make install > "$WORK/log-icu-x-install.txt" 2>&1 ) || die_log "icu-x-install" "$WORK/log-icu-x-install.txt"
    rm -rf "$xbuild"
    echo "ICU libs: $(ls "$PREFIX"/lib/libicu*.a 2>/dev/null | wc -l)"
    ls "$PREFIX"/lib/libicu*.a | xargs -n1 basename | tr '\n' ' '; echo
}

# ── Boost 1.86.0 (static; full headers) ─────────────────────────────────────
stage_boost() {
    if [ -f "$PREFIX/lib/libboost_program_options.a" ] && [ -f "$PREFIX/lib/libboost_iostreams.a" ]; then
        echo "== [boost] already installed, skipping =="; return 0
    fi
    log "Boost 1.86.0 (static: program_options regex thread date_time iostreams)"
    fetch "https://github.com/boostorg/boost/releases/download/boost-1.86.0/boost-1.86.0-cmake.tar.gz" "$DL/boost.tar.gz"
    [ -d "$SRC/boost-1.86.0" ] || tar -xzf "$DL/boost.tar.gz" -C "$SRC"
    python3 "$REPO_ROOT/scripts/patch_boost.py" "$SRC/boost-1.86.0"
    "$CMAKE_BIN" -G Ninja -S "$SRC/boost-1.86.0" -B "$BUILD/boost" \
        -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DBUILD_SHARED_LIBS=OFF \
        -DBOOST_INCLUDE_LIBRARIES="program_options;regex;thread;date_time;iostreams" \
        "${LAUNCHER[@]}" > "$WORK/log-boost-conf.txt" 2>&1 || die_log "boost-conf" "$WORK/log-boost-conf.txt"
    "$CMAKE_BIN" --build "$BUILD/boost" --target install -j"$JOBS" \
        > "$WORK/log-boost-make.txt" 2>&1 || die_log "boost-make" "$WORK/log-boost-make.txt"
    mkdir -p "$PREFIX/include"
    if [ -d "$SRC/boost-1.86.0/boost" ]; then
        cp -an "$SRC/boost-1.86.0/boost" "$PREFIX/include/"
    else
        find "$SRC/boost-1.86.0/libs" -type d -name include -print0 | while IFS= read -r -d '' d; do
            cp -an "$d/." "$PREFIX/include/" 2>/dev/null || true
        done
    fi
    [ -f "$PREFIX/include/boost/iostreams/categories.hpp" ] || { echo "boost headers missing"; exit 1; }
    rm -rf "$BUILD/boost"; ls "$PREFIX/lib"/libboost_*.a | xargs -n1 basename | tr '\n' ' '; echo
}

# ── Xerces-C 3.3.0 (static, ICU transcoder) ─────────────────────────────────
stage_xerces() {
    if [ -f "$PREFIX/lib/libxerces-c.a" ]; then echo "== [xerces] already installed, skipping =="; return 0; fi
    log "Xerces-C 3.3.0 (static, transcoder=icu)"
    fetch "https://github.com/apache/xerces-c/archive/refs/tags/v3.3.0.tar.gz" "$DL/xerces.tar.gz"
    [ -d "$SRC/xerces-c-3.3.0" ] || tar -xzf "$DL/xerces.tar.gz" -C "$SRC"
    "$CMAKE_BIN" -G Ninja -S "$SRC/xerces-c-3.3.0" -B "$BUILD/xerces" \
        -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DBUILD_SHARED_LIBS=OFF \
        -Dnetwork=OFF -Dtranscoder=icu -Dthreads=ON \
        -DCMAKE_PREFIX_PATH="$PREFIX" -DICU_ROOT="$PREFIX" \
        -DICU_INCLUDE_DIR="$PREFIX/include" \
        -DICU_UC_LIBRARY_RELEASE="$PREFIX/lib/libicuuc.a" -DICU_UC_LIBRARY="$PREFIX/lib/libicuuc.a" \
        -DICU_DATA_LIBRARY_RELEASE="$PREFIX/lib/libicudata.a" -DICU_DATA_LIBRARY="$PREFIX/lib/libicudata.a" \
        -DICU_I18N_LIBRARY_RELEASE="$PREFIX/lib/libicui18n.a" -DICU_I18N_LIBRARY="$PREFIX/lib/libicui18n.a" \
        "${LAUNCHER[@]}" \
        > "$WORK/log-xerces-conf.txt" 2>&1 || die_log "xerces-conf" "$WORK/log-xerces-conf.txt" 80
    "$CMAKE_BIN" --build "$BUILD/xerces" --target install -j"$JOBS" \
        > "$WORK/log-xerces-make.txt" 2>&1 || die_log "xerces-make" "$WORK/log-xerces-make.txt"
    rm -rf "$BUILD/xerces"; ls -la "$PREFIX/lib/libxerces-c.a"
}

# ── yaml-cpp 0.8.0 (static) ─────────────────────────────────────────────────
stage_yamlcpp() {
    if [ -f "$PREFIX/lib/libyaml-cpp.a" ]; then echo "== [yamlcpp] already installed, skipping =="; return 0; fi
    log "yaml-cpp 0.8.0 (static)"
    fetch "https://github.com/jbeder/yaml-cpp/archive/refs/tags/0.8.0.tar.gz" "$DL/yaml-cpp.tar.gz"
    [ -d "$SRC/yaml-cpp-0.8.0" ] || tar -xzf "$DL/yaml-cpp.tar.gz" -C "$SRC"
    "$CMAKE_BIN" -G Ninja -S "$SRC/yaml-cpp-0.8.0" -B "$BUILD/yamlcpp" \
        -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DBUILD_SHARED_LIBS=OFF \
        -DYAML_CPP_BUILD_TESTS=OFF -DYAML_CPP_BUILD_TOOLS=OFF "${LAUNCHER[@]}" \
        > "$WORK/log-yaml-conf.txt" 2>&1 || die_log "yaml-conf" "$WORK/log-yaml-conf.txt"
    "$CMAKE_BIN" --build "$BUILD/yamlcpp" --target install -j"$JOBS" \
        > "$WORK/log-yaml-make.txt" 2>&1 || die_log "yaml-make" "$WORK/log-yaml-make.txt"
    rm -rf "$BUILD/yamlcpp"; ls -la "$PREFIX/lib/libyaml-cpp.a"
}

# ── Eigen 3.4.0 (headers) ───────────────────────────────────────────────────
stage_eigen() {
    if [ -f "$PREFIX/share/eigen3/cmake/Eigen3Config.cmake" ]; then
        echo "== [eigen] already installed, skipping =="; return 0
    fi
    log "Eigen 3.4.0 (headers)"
    fetch "https://gitlab.com/libeigen/eigen/-/archive/3.4.0/eigen-3.4.0.tar.gz" "$DL/eigen.tar.gz"
    [ -d "$SRC/eigen-3.4.0" ] || tar -xzf "$DL/eigen.tar.gz" -C "$SRC"
    "$CMAKE_BIN" -G Ninja -S "$SRC/eigen-3.4.0" -B "$BUILD/eigen" \
        -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN" -DCMAKE_INSTALL_PREFIX="$PREFIX" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
        -DBUILD_TESTING=OFF -DEIGEN_BUILD_DOC=OFF -DEIGEN_BUILD_PKGCONFIG=OFF \
        > "$WORK/log-eigen-conf.txt" 2>&1 || die_log "eigen-conf" "$WORK/log-eigen-conf.txt"
    "$CMAKE_BIN" --build "$BUILD/eigen" --target install -j"$JOBS" \
        > "$WORK/log-eigen-make.txt" 2>&1 || die_log "eigen-make" "$WORK/log-eigen-make.txt"
    rm -rf "$BUILD/eigen"; ls -d "$PREFIX/share/eigen3/cmake" "$PREFIX/include/eigen3"
}

# ── CPython 3.11.9: host build python + static cross libpython3.11.a ────────
stage_python() {
    local pyver=3.11.9
    if [ -f "$PREFIX/lib/libpython3.11.a" ] && [ -x "$HOST/py311/bin/python3.11" ] && [ -f "$PREFIX/lib/python311.zip" ]; then
        echo "== [python] already built, skipping =="; return 0
    fi
    log "CPython $pyver (host build + OHOS static cross)"
    fetch "https://www.python.org/ftp/python/$pyver/Python-$pyver.tgz" "$DL/Python-$pyver.tgz"
    [ -d "$SRC/cpython-$pyver" ] || { tar -xzf "$DL/Python-$pyver.tgz" -C "$SRC" && mv "$SRC/Python-$pyver" "$SRC/cpython-$pyver"; }
    local pysrc="$SRC/cpython-$pyver"

    # 1. host python (build-time interpreter for FreeCAD's generate_from_py + cross --with-build-python)
    if [ ! -x "$HOST/py311/bin/python3.11" ]; then
        rm -rf "$BUILD/py-host"; mkdir -p "$BUILD/py-host"
        ( cd "$BUILD/py-host" && env -u CC -u CXX -u CFLAGS -u CXXFLAGS -u LDFLAGS \
            "$pysrc/configure" --prefix="$HOST/py311" --without-ensurepip --disable-test-modules \
            > "$WORK/log-pyhost-conf.txt" 2>&1 ) || die_log "py-host-conf" "$WORK/log-pyhost-conf.txt" 80
        ( cd "$BUILD/py-host" && env -u CC -u CXX -u CFLAGS -u CXXFLAGS -u LDFLAGS \
            make -j"$JOBS" > "$WORK/log-pyhost-make.txt" 2>&1 ) || die_log "py-host-make" "$WORK/log-pyhost-make.txt" 80
        ( cd "$BUILD/py-host" && env -u CC -u CXX -u CFLAGS -u CXXFLAGS -u LDFLAGS \
            make install > "$WORK/log-pyhost-install.txt" 2>&1 ) || die_log "py-host-install" "$WORK/log-pyhost-install.txt"
        rm -rf "$BUILD/py-host"
    fi
    "$HOST/py311/bin/python3.11" -V

    # 2. cross build: static libpython3.11.a (-fPIC), builtin stdlib modules
    mkdir -p "$WORK/xtools"
    cat > "$WORK/xtools/ohos-cc" <<EOF
#!/usr/bin/env bash
if [ "\$#" -eq 1 ] && [ "\$1" = "--print-multiarch" ]; then
  echo "aarch64-linux-gnu"
  exit 0
fi
exec "$CC_BIN" "\$@"
EOF
    chmod +x "$WORK/xtools/ohos-cc"
    rm -rf "$BUILD/py-cross"; mkdir -p "$BUILD/py-cross"
    (
        cd "$BUILD/py-cross"
        export CC="$WORK/xtools/ohos-cc" CXX="$CXX_BIN" AR="$LLVM/llvm-ar" RANLIB="$LLVM/llvm-ranlib" \
               STRIP="$LLVM/llvm-strip" READELF="$LLVM/llvm-readelf" NM="$LLVM/llvm-nm" \
               OBJDUMP="$LLVM/llvm-objdump"
        export ac_cv_file__dev_ptmx=yes ac_cv_file__dev_ptc=no ac_cv_buggy_getaddrinfo=no \
               ac_cv_lib_intl_textdomain=no ac_cv_header_libintl_h=no
        export CFLAGS="-O2 -fPIC -fno-lto" CXXFLAGS="-O2 -fPIC -fno-lto"
        export LDFLAGS="-Wl,-z,max-page-size=16384"
        "$pysrc/configure" \
            --host=aarch64-unknown-linux-musl --build=x86_64-pc-linux-gnu \
            --prefix="$PREFIX" --with-build-python="$HOST/py311/bin/python3.11" \
            --disable-shared --enable-static --without-ensurepip --disable-test-modules \
            --disable-ipv6 > "$WORK/log-py-cross-conf.txt" 2>&1
    ) || die_log "py-cross-conf" "$WORK/log-py-cross-conf.txt" 100
    ( cd "$BUILD/py-cross" && make -j"$JOBS" > "$WORK/log-py-cross-make.txt" 2>&1 ) || die_log "py-cross-make" "$WORK/log-py-cross-make.txt" 80
    ls -la "$BUILD/py-cross/libpython3.11.a" | head -2
    ( cd "$BUILD/py-cross" && make install > "$WORK/log-py-cross-install.txt" 2>&1 ) || die_log "py-cross-install" "$WORK/log-py-cross-install.txt" 60
    test -f "$PREFIX/lib/libpython3.11.a"
    test -f "$PREFIX/include/python3.11/Python.h"
    echo "builtin modules in libpython: $(ls "$BUILD/py-cross"/*.o 2>/dev/null | wc -l) objs in build dir"
    find "$PREFIX/lib/python3.11" -name "*.so" | head -10 || true

    # 3. stdlib zip for runtime zipimport (placed in HAP rawfile, extracted to filesDir)
    local stdlib="$PREFIX/lib/python3.11"
    local zstage="$BUILD/py-zip"; rm -rf "$zstage"; mkdir -p "$zstage"
    ( cd "$stdlib" && cp -a --parents $(ls -A | grep -v -E '^(site-packages|lib-dynload|config-|__pycache__|test|idlelib|tkinter|turtledemo|lib2to3|ensurepip|venv|distutils|unittest|pydoc_data)$') "$zstage/" )
    find "$zstage" -name "__pycache__" -type d -prune -exec rm -rf {} + 2>/dev/null || true
    ( cd "$zstage" && zip -r -q -9 "$PREFIX/lib/python311.zip" . )
    rm -rf "$zstage"
    ls -la "$PREFIX/lib/python311.zip" "$PREFIX/lib/libpython3.11.a"
}

# ── libc++ 18 / libc++abi / libunwind for OHOS (upstream clang-18, C++23 std::format) ──
# FreeCAD 26.3 requires C++23 (std::format, ranges::to, ...) and clang >= 18, while the
# OpenHarmony 5.0/6.0 SDK ships clang 15 + incomplete libc++ 15. Build an ABI-compatible
# libc++ 18 runtime (SONAME libc++_shared.so) against the OHOS musl sysroot instead.
stage_libcxx18() {
    local pfx="$DEPS/ohos-clang18"
    if [ -f "$pfx/lib/libc++_shared.so" ] && [ -e "$pfx/lib/libc++.so" ] && [ -f "$pfx/include/c++/v1/format" ] \
        && grep -q "_LIBCPP_ABI_NAMESPACE __n1" "$pfx/include/c++/v1/__config_site" 2>/dev/null \
        && "$LLVM/llvm-readelf" -d "$pfx/lib/libc++_shared.so" 2>/dev/null | grep -q "SONAME.*libc++_shared.so"; then
        echo "== [libcxx18] already built, skipping =="; return 0
    fi
    log "LLVM 18.1.8 runtimes for OHOS: libc++ + libc++abi + libunwind (clang-18, musl)"
    command -v clang-18 >/dev/null 2>&1 || { echo "clang-18 not installed"; exit 1; }
    command -v ld.lld >/dev/null 2>&1 || sudo ln -sf "$(command -v ld.lld-18)" /usr/local/bin/ld.lld
    export OHOS_LIBCXX18_PREFIX="$pfx"
    # upstream clang-18's OHOS toolchain appends -latomic/-lgcc when linking C++; the OHOS
    # sysroot has neither (aarch64 atomics are inline, compiler-rt builtins replace libgcc).
    mkdir -p "$pfx/lib"
    printf 'int __fc_lib_stub;\n' > "$WORK/fcstub.c"
    "$CC_BIN" -c "$WORK/fcstub.c" -o "$WORK/fcstub.o"
    for a in libgcc.a libatomic.a; do
        [ -f "$pfx/lib/$a" ] || "$LLVM/llvm-ar" rcs "$pfx/lib/$a" "$WORK/fcstub.o"
    done
    fetch "https://github.com/llvm/llvm-project/releases/download/llvmorg-18.1.8/llvm-project-18.1.8.src.tar.xz" \
          "$DL/llvm-project-18.1.8.tar.xz"
    if [ ! -d "$SRC/llvm-project-18.1.8/libcxx" ]; then
        mkdir -p "$SRC/llvm-project-18.1.8"
        tar -xJf "$DL/llvm-project-18.1.8.tar.xz" -C "$SRC/llvm-project-18.1.8" --strip-components=1 \
            llvm-project-18.1.8.src/libcxx llvm-project-18.1.8.src/libcxxabi llvm-project-18.1.8.src/libunwind \
            llvm-project-18.1.8.src/cmake llvm-project-18.1.8.src/runtimes llvm-project-18.1.8.src/third-party llvm-project-18.1.8.src/llvm/cmake 2>/dev/null \
            || tar -xJf "$DL/llvm-project-18.1.8.tar.xz" -C "$SRC/llvm-project-18.1.8" --strip-components=1
    fi
    rm -rf "$BUILD/libcxx18"; mkdir -p "$BUILD/libcxx18"
    "$CMAKE_BIN" -G Ninja -S "$SRC/llvm-project-18.1.8/runtimes" -B "$BUILD/libcxx18" \
        -DCMAKE_TOOLCHAIN_FILE="$REPO_ROOT/cmake/ohos-clang18-runtimes.cmake" \
        -DLLVM_ENABLE_RUNTIMES="libcxx;libcxxabi;libunwind" \
        -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_DOCS=OFF -DLLVM_ENABLE_ASSERTIONS=OFF \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$pfx" \
        -DLIBCXX_ENABLE_SHARED=ON -DLIBCXX_ENABLE_STATIC=OFF \
        -DLIBCXXABI_ENABLE_SHARED=OFF -DLIBCXXABI_ENABLE_STATIC=ON \
        -DLIBCXXABI_USE_LLVM_UNWINDER=ON -DLIBCXXABI_ENABLE_STATIC_UNWINDER=ON \
        -DLIBCXX_CXX_ABI=libcxxabi -DLIBCXX_ENABLE_STATIC_ABI_LIBRARY=ON \
        -DLIBCXX_HAS_MUSL_LIBC=ON -DLIBCXXABI_HAS_MUSL_LIBC=ON \
        -DLIBUNWIND_ENABLE_SHARED=OFF -DLIBUNWIND_ENABLE_STATIC=ON \
        -DLIBCXX_INCLUDE_TESTS=OFF -DLIBCXXABI_INCLUDE_TESTS=OFF -DLIBUNWIND_INCLUDE_TESTS=OFF \
        -DLIBCXXABI_HAS_CXA_THREAD_ATEXIT_IMPL=OFF \
        -DLIBCXX_ABI_NAMESPACE=__n1 \
        > "$WORK/log-libcxx18-conf.txt" 2>&1 || die_log "libcxx18-conf" "$WORK/log-libcxx18-conf.txt" 80
    "$CMAKE_BIN" --build "$BUILD/libcxx18" -j"$JOBS" > "$WORK/log-libcxx18-build.txt" 2>&1 \
        || die_log "libcxx18-build" "$WORK/log-libcxx18-build.txt" 80
    "$CMAKE_BIN" --build "$BUILD/libcxx18" --target install > "$WORK/log-libcxx18-install.txt" 2>&1 \
        || die_log "libcxx18-install" "$WORK/log-libcxx18-install.txt" 60
    rm -rf "$BUILD/libcxx18"
    local so
    so="$(ls "$pfx/lib"/libc++.so.1* 2>/dev/null | head -1)"
    if [ -z "$so" ]; then echo "libc++.so.1 not found in $pfx/lib"; ls -la "$pfx/lib"; exit 1; fi
    cp -f "$so" "$pfx/lib/libc++_shared.so"
    patchelf --set-soname libc++_shared.so "$pfx/lib/libc++_shared.so"
    ln -sf libc++_shared.so "$pfx/lib/libc++.so"
    "$LLVM/llvm-readelf" -d "$pfx/lib/libc++_shared.so" | grep -q "SONAME.*libc++_shared.so"
    ls -la "$pfx/lib/libc++_shared.so" "$pfx/include/c++/v1/format"
}

# ── package prefix for the FreeCAD workflow ─────────────────────────────────
stage_package() {
    log "Package deps -> $WORK/fc-ohos-deps-v1.tar.xz"
    rm -rf "$BUILD/py-cross" "$BUILD/py-host" 2>/dev/null || true
    # keep prefix lean: drop static objects of deps we linked shared, .la files, docs
    find "$DEPS" -name "*.la" -delete 2>/dev/null || true
    find "$DEPS" -name "__pycache__" -type d -prune -exec rm -rf {} + 2>/dev/null || true
    rm -rf "$DEPS/host/icu-host" 2>/dev/null || true
    du -sh "$DEPS"/* "$DEPS"/qtwork/* 2>/dev/null || true
    mkdir -p "$WORK/out"
    XZ_OPT="-T0 -6" tar -cJf "$WORK/out/fc-ohos-deps-v1.tar.xz" -C "$WORK" deps
    ( cd "$WORK/out" && sha256sum fc-ohos-deps-v1.tar.xz > SHA256SUMS-deps.txt )
    {
        echo "FreeCAD HarmonyOS dependency prefix (aarch64-unknown-linux-ohos, OpenHarmony 5.0 API 12, musl)"
        echo "Built: $(date -u +%FT%TZ)"
        echo "Qt: 6.8.3 (Core/Concurrent/Network/Xml/Gui + host tools; tzhazuma/qt6-openharmony build recipe)"
        echo "OpenCASCADE: 7.9.3 (shared; Visualization + Draw off; DataExchange on)"
        echo "CPython: 3.11.9 (static libpython3.11.a -fPIC; builtin stdlib modules; python311.zip)"
        echo "ICU: 74.2 (static)  Boost: 1.86.0  Xerces-C: 3.3.0  yaml-cpp: 0.8.0  Eigen: 3.4.0"
        echo "FreeType: 2.13.3  HarfBuzz: 10.0.1 (static)"
        echo "--- sha256 ---"
        cat "$WORK/out/SHA256SUMS-deps.txt"
    } > "$WORK/out/build-summary-deps.txt"
    cat "$WORK/out/SHA256SUMS-deps.txt"
    ls -la "$WORK/out/fc-ohos-deps-v1.tar.xz"
}

for st in "$@"; do
    case "$st" in
        qt) stage_qt ;;
        freetype) stage_freetype ;;
        harfbuzz) stage_harfbuzz ;;
        occt) stage_occt ;;
        icu) stage_icu ;;
        boost) stage_boost ;;
        xerces) stage_xerces ;;
        yamlcpp) stage_yamlcpp ;;
        eigen) stage_eigen ;;
        python) stage_python ;;
        libcxx18) stage_libcxx18 ;;
        package) stage_package ;;
        *) echo "unknown stage: $st"; exit 2 ;;
    esac
done
