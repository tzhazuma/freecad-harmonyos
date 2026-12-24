#!/usr/bin/env bash
# Cross-build FreeCAD 26.3 non-GUI core (Base + App + Part/OCCT + Materials, CPython embedded)
# for OpenHarmony 5.0 API 12 (aarch64-unknown-linux-ohos) and stage the native payload into
# harmony/entry/libs/arm64-v8a + harmony/entry/src/main/resources/rawfile/fcpython.tar.
#
# Usage: build-freecad-ohos.sh <stage>
#   stages: src | config | build | stage | payload | verify
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${WORK:-$REPO_ROOT/work}"
TC_ROOT="${TC_ROOT:-$REPO_ROOT/.ohos-toolchain}"
NDK="$TC_ROOT/ohos-sdk/12/native"
LLVM="$NDK/llvm/bin"
SYSROOT_LIB="$NDK/sysroot/usr/lib/aarch64-linux-ohos"
DEPS="$WORK/deps"
PREFIX="$DEPS/ohos"
HOSTPY="$DEPS/host/py311/bin/python3.11"
QT="$DEPS/qtwork/ohos"
QTHOST="$DEPS/qtwork/host"
FC_SRC="$WORK/src/FreeCAD"
FC_BUILD="$WORK/build/freecad"
LIBS="$REPO_ROOT/harmony/entry/libs/arm64-v8a"
RAWFILE="$REPO_ROOT/harmony/entry/src/main/resources/rawfile"
JOBS="${JOBS:-4}"
FREECAD_REF="${FREECAD_REF:-26.3}"
FREECAD_COMMIT_EXPECT="${FREECAD_COMMIT_EXPECT:-bdfd04f951df2520c80ef7229a83e37b1d89d4a2}"

export OHOS_NDK_ROOT="$NDK"
export OHOS_DEPS_PREFIX="$PREFIX"
export OHOS_LIBCXX18_PREFIX="$DEPS/ohos-clang18"
export PATH="$LLVM:$PATH"
export CMAKE_MAKE_PROGRAM="$(command -v ninja)"
mkdir -p "$WORK" "$LIBS" "$RAWFILE" "$FC_BUILD"

log() { printf '\n=== %s ===\n' "$*"; }
tail_log() { echo "---- tail $1 (last ${2:-80} lines) ----"; tail -n "${2:-80}" "$1" || true; echo "----"; }
die_log() { echo "STAGE FAILED: $1"; tail_log "$2" "${3:-80}"; exit 1; }

find_one() { # name
    local f
    f="$(find "$FC_BUILD" -name "$1" -type f 2>/dev/null | head -1 || true)"
    if [ -z "$f" ]; then echo "not-built: $1" >&2; return 1; fi
    echo "$f"
}

stage_src() {
    log "Fetch FreeCAD $FREECAD_REF source + GSL submodule + OHOS patches"
    if [ ! -d "$FC_SRC/.git" ]; then
        rm -rf "$FC_SRC"
        git clone --depth 1 --branch "$FREECAD_REF" https://github.com/FreeCAD/FreeCAD.git "$FC_SRC" \
            > "$WORK/log-fc-clone.txt" 2>&1 || die_log "fc-clone" "$WORK/log-fc-clone.txt" 40
    fi
    ( cd "$FC_SRC" && git rev-parse HEAD | tee "$WORK/freecad-commit.txt" )
    local got
    got="$(cat "$WORK/freecad-commit.txt")"
    if [ "$got" != "$FREECAD_COMMIT_EXPECT" ]; then
        echo "NOTE: tag $FREECAD_REF resolved to $got (expected $FREECAD_COMMIT_EXPECT)"
    fi
    ( cd "$FC_SRC" && git submodule update --init --depth 1 src/3rdParty/GSL > "$WORK/log-fc-submod.txt" 2>&1 ) \
        || { tail_log "$WORK/log-fc-submod.txt" 30; echo "WARN: GSL submodule init failed (continuing)"; }
    python3 "$REPO_ROOT/scripts/patch_freecad.py" "$FC_SRC" | tee "$WORK/log-fc-patch.txt"
}

stage_config() {
    log "CMake configure FreeCAD $FREECAD_REF (BUILD_GUI=OFF, Base+App+Part+Materials)"
    test -x "$HOSTPY" || { echo "host python missing: $HOSTPY"; exit 1; }
    test -f "$PREFIX/lib/libpython3.11.a" || { echo "static libpython missing"; exit 1; }
    test -d "$QT/lib/cmake/Qt6" || { echo "Qt OHOS prefix missing: $QT"; exit 1; }
    if [ ! -f "$FC_BUILD/.configured-ok" ]; then
        # no marker from a previous successful configure of this exact tree -> start clean
        rm -rf "$FC_BUILD"
        mkdir -p "$FC_BUILD"
    fi
    rm -f "$FC_BUILD/CMakeCache.txt"
    set +e
    cmake -G Ninja -S "$FC_SRC" -B "$FC_BUILD" \
        -DCMAKE_TOOLCHAIN_FILE="$REPO_ROOT/cmake/ohos-clang18-toolchain.cmake" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
        -DCMAKE_PREFIX_PATH="$PREFIX;$QT" \
        -DQt6_DIR="$QT/lib/cmake/Qt6" \
        -DQT_HOST_PATH="$QTHOST" \
        -DPython3_EXECUTABLE="$HOSTPY" \
        -DPython3_INCLUDE_DIR="$PREFIX/include/python3.11" \
        -DPython3_LIBRARY="$PREFIX/lib/libpython3.11.a" \
        -DPython3_LIBRARIES="$PREFIX/lib/libpython3.11.a" \
        -DICU_INCLUDE_DIR="$PREFIX/include" \
        -DICU_UC_LIBRARY_RELEASE="$PREFIX/lib/libicuuc.a" -DICU_UC_LIBRARY="$PREFIX/lib/libicuuc.a" \
        -DICU_DATA_LIBRARY_RELEASE="$PREFIX/lib/libicudata.a" -DICU_DATA_LIBRARY="$PREFIX/lib/libicudata.a" \
        -DICU_I18N_LIBRARY_RELEASE="$PREFIX/lib/libicui18n.a" -DICU_I18N_LIBRARY="$PREFIX/lib/libicui18n.a" \
        -DPython_EXECUTABLE="$HOSTPY" \
        -DPython_INCLUDE_DIR="$PREFIX/include/python3.11" \
        -DPython_LIBRARY="$PREFIX/lib/libpython3.11.a" \
        -DPython_LIBRARIES="$PREFIX/lib/libpython3.11.a" \
        -DBUILD_DYNAMIC_LINK_PYTHON=ON \
        -DINSTALL_TO_SITEPACKAGES=OFF \
        -DBUILD_GUI=OFF \
        -DBUILD_PART=ON \
        -DBUILD_MATERIAL=ON \
        -DBUILD_FEM=OFF -DBUILD_TEMPLATE=OFF -DBUILD_ADDONMGR=OFF -DBUILD_BIM=OFF \
        -DBUILD_DRAFT=OFF -DBUILD_HELP=OFF -DBUILD_IMPORT=OFF -DBUILD_INSPECTION=OFF \
        -DBUILD_JTREADER=OFF -DBUILD_MATERIAL_EXTERNAL=OFF -DBUILD_MESH=OFF \
        -DBUILD_MESH_PART=OFF -DBUILD_FLAT_MESH=OFF -DBUILD_OPENSCAD=OFF \
        -DBUILD_PART_DESIGN=OFF -DBUILD_CAM=OFF -DBUILD_ASSEMBLY=OFF -DBUILD_PLOT=OFF \
        -DBUILD_POINTS=OFF -DBUILD_REVERSEENGINEERING=OFF -DBUILD_ROBOT=OFF \
        -DBUILD_SHOW=OFF -DBUILD_SKETCHER=OFF -DBUILD_SPREADSHEET=OFF -DBUILD_START=OFF \
        -DBUILD_TEST=OFF -DBUILD_MEASURE=OFF -DBUILD_TECHDRAW=OFF -DBUILD_TUX=OFF \
        -DBUILD_WEB=OFF -DBUILD_SURFACE=OFF \
        -DBUILD_FEM_NETGEN=OFF -DENABLE_DEVELOPER_TESTS=OFF -DFREECAD_USE_PCL=OFF \
        -DFREECAD_USE_SHIBOKEN=OFF -DFREECAD_USE_PYSIDE=OFF -DFREECAD_USE_EXTERNAL_SMESH=OFF \
        -DFREECAD_USE_EXTERNAL_PYCXX=OFF -DFREECAD_USE_EXTERNAL_COIN_PIVY=OFF \
        -DFREECAD_USE_EXTERNAL_ZIPIOS=OFF -DFREECAD_USE_EXTERNAL_JSON=OFF \
        -DFREECAD_USE_EXTERNAL_KDL=OFF -DFREECAD_USE_EXTERNAL_KDTREE=OFF \
        -DFREECAD_USE_EXTERNAL_CLIPPER2=OFF -DFREECAD_USE_EXTERNAL_E57FORMAT=OFF \
        -DFREECAD_USE_EXTERNAL_ONDSELSOLVER=OFF \
        -DFREECAD_USE_FREETYPE=ON -DFREECAD_USE_QT_DIALOGS=OFF -DFREECAD_USE_CCACHE=OFF \
        -DFREECAD_RCC_COMPRESSION_ALGO=zlib -DFREECAD_RCC_COMPRESSION_LEVEL=9 \
        -DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
        -DCMAKE_SHARED_LINKER_FLAGS="-Wl,-rpath,\$ORIGIN -Wl,--allow-shlib-undefined" \
        -DCMAKE_MODULE_LINKER_FLAGS="-Wl,-rpath,\$ORIGIN" \
        > "$WORK/log-fc-configure.txt" 2>&1
    local rc=$?
    set -e
    grep -E "Could NOT find|CMake Error|CMake Warning \(dev\)|missing|FATAL|Configuring done|Generating done" "$WORK/log-fc-configure.txt" | tail -40 || true
    if [ $rc -ne 0 ]; then die_log "fc-config" "$WORK/log-fc-configure.txt" 120; fi
    touch "$FC_BUILD/.configured-ok"
    echo "configure OK"
}

stage_build() {
    log "Build FreeCAD targets: FreeCADBase FreeCADApp FreeCADMainPy Materials Part"
    export LIBRARY_PATH="$PREFIX/lib:${LIBRARY_PATH:-}"
    set +e
    cmake --build "$FC_BUILD" -j"$JOBS" --target FreeCADBase FreeCADApp FreeCADMainPy Materials Part \
        > "$WORK/log-fc-build.txt" 2>&1
    local rc=$?
    set -e
    if [ $rc -ne 0 ]; then
        echo "== distinct error lines =="
        grep -E "error:" "$WORK/log-fc-build.txt" | sed 's/^.*error: //' | sort | uniq -c | sort -rn | head -40 || true
        echo "== failed targets =="
        grep -E "^FAILED:" "$WORK/log-fc-build.txt" | head -40 || true
        echo "== progress =="
        grep -oE "\[[0-9]+/[0-9]+\]" "$WORK/log-fc-build.txt" | tail -2 || true
        die_log "fc-build" "$WORK/log-fc-build.txt" 60
    fi
    grep -oE "\[[0-9]+/[0-9]+\]" "$WORK/log-fc-build.txt" | tail -1 || true
    for f in libFreeCADBase.so libFreeCADApp.so FreeCAD.so Part.so Materials.so; do
        find_one "$f" || true
    done
}

stage_stage() {
    log "Stage native libraries into harmony/entry/libs/arm64-v8a"
    mkdir -p "$LIBS"
    rm -f "$LIBS"/*.so "$LIBS"/*.so.* 2>/dev/null || true
    local f
    for f in libFreeCADBase.so libFreeCADApp.so FreeCAD.so Part.so Materials.so; do
        local src
        src="$(find_one "$f")"
        cp -L "$src" "$LIBS/$f"
        echo "staged $f <- $src ($(stat -c%s "$src") B)"
    done
    # OCCT shared toolkits: the installed real file is libTKBRep.so.7.9.3 but its DT_SONAME is
    # libTKBRep.so.7.9, so package each toolkit under its exact SONAME filename.
    local n=0
    for f in "$PREFIX"/lib/libTK*.so*; do
        [ -f "$f" ] || continue
        [ -L "$f" ] && continue
        local sn
        sn="$("$LLVM/llvm-readelf" -d "$f" 2>/dev/null | sed -n 's/.*(SONAME).*\[\(.*\)\].*/\1/p' | head -1)"
        [ -n "$sn" ] || sn="$(basename "$f")"
        cp -L "$f" "$LIBS/$sn"
        n=$((n + 1))
    done
    echo "staged $n OCCT TK*.so libs (by SONAME)"
    # Qt (non-GUI modules used by FreeCAD Base/App); payload filename == DT_NEEDED (SONAME)
    for q in libQt6Core.so.6 libQt6Xml.so.6 libQt6Concurrent.so.6 libQt6Network.so.6; do
        if [ -e "$QT/lib/$q" ]; then
            cp -L "$QT/lib/$q" "$LIBS/$q"
            echo "staged $q"
        else
            echo "NOTE: $q not present in Qt prefix"
        fi
    done
    # libc++ 18 runtime (built for OHOS musl with clang-18; SONAME libc++_shared.so, ABI
    # compatible with the NDK clang-15 built Qt/OCCT libs; FreeCAD needs C++23 std::format)
    cp -L "$DEPS/ohos-clang18/lib/libc++_shared.so" "$LIBS/libc++_shared.so"
    echo "staged libc++_shared.so (LLVM 18.1.8 runtime)"
    # strip debug/unneeded symbols from the prebuilt libs (hvigor-built libfreecad_napi.so is added later)
    for f in "$LIBS"/*.so "$LIBS"/*.so.*; do
        [ -f "$f" ] || continue
        case "$(basename "$f")" in
            libfreecad_napi.so) continue ;;
        esac
        "$LLVM/llvm-strip" --strip-unneeded "$f" 2>/dev/null || true
    done
    du -sh "$LIBS" | tail -1
    ls -la "$LIBS" | wc -l
}

stage_payload() {
    log "Build rawfile fcpython.tar (python311.zip + Mod/Part + Mod/Material + Ext/freecad)"
    python3 "$REPO_ROOT/scripts/make_payload.py" "$FC_SRC" "$PREFIX/lib/python311.zip" "$RAWFILE/fcpython.tar"
}

stage_verify() {
    log "Verify NEEDED closure / ELF64 AArch64 / key symbols"
    python3 "$REPO_ROOT/scripts/check_closure.py" \
        --libs-dir "$LIBS" --sysroot-lib-dir "$SYSROOT_LIB" \
        --readelf "$LLVM/llvm-readelf" --nm "$LLVM/llvm-nm"
}

stage_write_manifest() {
    log "Write work/out/freecad-manifest.txt"
    mkdir -p "$WORK/out"
    {
        echo "FreeCAD ref: $FREECAD_REF"
        echo "FreeCAD commit: $(cat "$WORK/freecad-commit.txt" 2>/dev/null || echo unknown)"
        echo "Modules built: FreeCADBase, FreeCADApp, FreeCADMainPy (FreeCAD.so), Materials, Part (Part.so)"
        echo "Modules disabled: GUI (Qt Widgets/Coin3D), FEM, BIM, Draft, Sketcher, PartDesign, Mesh, MeshPart, Import, TechDraw, Spreadsheet, CAM, Assembly, ..."
        echo "--- libs staged into entry/libs/arm64-v8a ---"
        ( cd "$LIBS" && ls -la --time-style=+ | awk '{print $5, $6}' )
    } > "$WORK/out/freecad-manifest.txt"
    tail -5 "$WORK/out/freecad-manifest.txt"
}

case "${1:-}" in
    src) stage_src ;;
    config) stage_config ;;
    build) stage_build ;;
    stage) stage_stage ;;
    payload) stage_payload ;;
    verify) stage_verify ;;
    manifest) stage_write_manifest ;;
    *) echo "usage: $0 {src|config|build|stage|payload|verify|manifest}"; exit 2 ;;
esac
