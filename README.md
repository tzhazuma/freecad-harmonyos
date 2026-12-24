# freecad-harmonyos

**FreeCAD 26.3 non-GUI core (`Base` + `App` + `Part`/OCCT 7.9.3 + `Materials`) and CPython 3.11.9, cross-compiled for OpenHarmony 5.0 (API 12, `aarch64-unknown-linux-ohos`, musl), wrapped in a C ABI + NAPI bridge and an ArkUI parametric-modeling workbench `.hap`.**

Everything is built from source inside GitHub Actions on `ubuntu-latest` against the public OpenHarmony 5.0.0 SDK/NDK (API 12); no prebuilt FreeCAD/OCCT/Qt/Python binaries are downloaded, and nothing is stubbed in the ArkUI layer: the shapes, volumes, tessellation triangles and STEP/STL/BREP exports are produced by the real cross-compiled FreeCAD `Part` module on OpenCASCADE 7.9.3.

## Release

- Release: **`v26.3-ohos`** — https://github.com/tzhazuma/freecad-harmonyos/releases/tag/v26.3-ohos
- Asset: **`freecad-26.3-openharmony-arm64.hap`**
- Dependency prefix release: **`fc-ohos-deps-v1`** — https://github.com/tzhazuma/freecad-harmonyos/releases/tag/fc-ohos-deps-v1 (`fc-ohos-deps-v1.tar.xz`, ~1 GB, the cross-built Qt/OCCT/Python/ICU/Boost/Xerces/yaml-cpp/Eigen/FreeType/HarfBuzz prefix)

| Item | Value |
|---|---|
| Bundle | `org.freecad.harmonyos` |
| versionName / versionCode | `26.3` / `260300` |
| HAP size | 58,360,154 bytes |
| HAP SHA256 | `5b5b834c82924817d0c73e24cfde42a00881a7c1ee0a19bdc32d9db4f111608c` |
| Signing | offline `hap-sign-tool.jar` with the public OpenHarmony debug/application materials in `signing/`; `verify-app` passed in CI |
| Device support | arm64-v8a (`libs/arm64-v8a`), API 12 (`compatibleSdkVersion` 12, `runtimeOS: OpenHarmony`) |

## What is inside

### FreeCAD 26.3 (upstream `FreeCAD/FreeCAD`, tag `26.3`, commit `bdfd04f951df2520c80ef7229a83e37b1d89d4a2`)

Built modules (the only ones that are configured; all others are `OFF`):

| Target | Output | Notes |
|---|---|---|
| `FreeCADBase` | `libFreeCADBase.so` | FreeCAD `Base`: Console, Interpreter, Zipios, Xerces-C, ICU, Boost, PyCXX, `fc_version`; **embeds the static `libpython3.11.a`** (this is also where the Python C API symbols exported to the bridge come from) |
| `FreeCADApp` | `libFreeCADApp.so` | FreeCAD `App`: `Application`, documents, properties, `Metadata` (yaml-cpp), exception/undo layers; links Qt 6.8.3 `Qt6Core` + `Qt6Xml` |
| `FreeCADMainPy` | `FreeCAD.so` | the `import FreeCAD` Python module |
| `Materials` | `Materials.so` | Material workbench App module (`Mod/Material/App`, required by `Part`) |
| `Part` | `Part.so` | `import Part` — OCCT-backed `Part.makeBox/makeCylinder/makeSphere/makeCone/makeTorus`, booleans (`fuse`/`cut`/`common`), `makeFillet`, `tessellate()`, `exportStep`/`exportStl`/`exportBrep`; links 34 OCCT 7.9.3 toolkits |

Disabled: `BUILD_GUI=OFF` (no Qt Widgets, no Coin3D/Pivy, no OpenGL), and `FEM`, `BIM`, `Draft`, `Sketcher`, `PartDesign`, `Mesh`, `MeshPart`, `FlatMesh`, `Import`, `Inspection`, `Measure`, `TechDraw`, `Spreadsheet`, `CAM`, `Assembly`, `Surface`, `ReverseEngineering`, `Robot`, `Points`, `Plot`, `Web`, `Start`, `Help`, `AddonMgr`, `Test`, `Tux`, `JTReader`, developer tests. `Materials` is the only companion Mod of `Part` (`CheckInterModuleDependencies`: `BUILD_PART` requires `BUILD_MATERIAL`).

### Cross-compiled dependencies (`fc-ohos-deps-v1`, built by `scripts/build-deps-ohos.sh`)

| Dependency | Version | Build |
|---|---|---|
| Qt (qtbase) | 6.8.3 | host tools (`moc`, `rcc`, …) + OHOS cross `Qt6Core`, `Qt6Concurrent`, `Qt6Network`, `Qt6Xml` (+ `Qt6Gui`/OHOS QPA built but not packaged). Recipe: `qt/build-qtbase-ohos.sh` + `patches/qtbase-6.8.3-ohos.patch` (from `tzhazuma/qt6-openharmony`, cross configure adjusted to keep `network`+`xml` enabled) |
| OpenCASCADE | 7.9.3 (`V7_9_3`) | shared (`libTK*.so`), DataExchange on (STEP/IGES/STL/GLTF), Draw/Tcl/VTK/FreeType off; `scripts/patch_occt.py` trims the Visualization module to `TKService`+`TKV3d` (the two platform-independent toolkits that `TKDESTEP`→`TKXCAF` pulls in) and drops the GL/GLES/VTK/D3D renderers |
| LLVM runtimes | 18.1.8 (`libc++`, `libc++abi`, `libunwind`) | **why**: FreeCAD 26.3 requires C++23 (`std::format`, ranges) and clang ≥ 18, while the OpenHarmony 5.0/6.0 SDK ships clang 15 + incomplete libc++ 15. Cross-built for OHOS musl with upstream `clang-18` + `lld-18` (`cmake/ohos-clang18-runtimes.cmake`), installed to `deps/ohos-clang18`, shipped as `libc++_shared.so` (SONAME preserved, ABI compatible with the NDK-15 built Qt/OCCT libs) |
| CPython | 3.11.9 | **static** `libpython3.11.a` compiled with `-O2 -fPIC -fno-lto`, builtin stdlib extension modules (`_io`, `math`, `_struct`, `_datetime`, `zlib`, `unicodedata`, `_json`, `_pickle`, `binascii`, `_random`, `_collections`, `itertools`, `_sre`, `array`, `_csv`, `fcntl`, `select`, …), stdlib zipped to `python311.zip` for `zipimport`; host `python3.11` built for `--with-build-python` and FreeCAD's `generate_from_py` |
| ICU | 74.2 | static (`libicuuc.a`, `libicui18n.a`, `libicudata.a`), host tools + cross with `--with-cross-build` |
| Boost | 1.86.0 | static (`program_options`, `regex`, `thread`, `date_time`, `iostreams`) + full header tree |
| Xerces-C | 3.3.0 | static, `transcoder=icu` (musl has no iconv), `network=OFF` |
| yaml-cpp | 0.8.0 | static |
| Eigen | 3.4.0 | headers |
| FreeType / HarfBuzz | 2.13.3 / 10.0.1 | static (`Part.makeWireString` support) |

### FreeCAD source patches (`scripts/patch_freecad.py`, applied in CI; idempotent)

1. `cMake/FreeCAD_Helpers/SetupBoost.cmake` — don't append `pthread` on OHOS musl (`if(UNIX AND NOT APPLE AND NOT OHOS)`, `OHOS` comes from `cmake/ohos-aarch64-toolchain.cmake`).
2. `CMakeLists.txt` — `find_package(ICU REQUIRED COMPONENTS uc i18n data)`: static `libicudata.a` must be linked explicitly.
3. `src/App/CMakeLists.txt` — guard `qt_find_and_add_translation` / `qt_create_resource_file` / `qt_add_resources` with `if(COMMAND qt_find_and_add_translation)`: the qtbase-only Qt has no `LinguistTools`, and FreeCAD 26.3 calls the translation macro unconditionally in the non-GUI build (upstream `BUILD_GUI=OFF` configure bug).
4. `src/App/Application.cpp` — `getUserHome()` honours `$HOME` before `getpwuid_r()`: OpenHarmony app uids have no `/etc/passwd` entry.
5. `src/App/ApplicationDirectories.cpp` — `findHomePath()` honours `$FREECAD_HOME_PATH`: in a `.hap` the native libraries live in a read-only directory, so the bridge points FreeCAD's home (`<home>/Mod`, `<home>/Ext`) at the app's writable `filesDir`.

`cmake/ohos-aarch64-toolchain.cmake` drives the dependency cross builds (OHOS NDK clang 15/clang++ 15, `CMAKE_SYSROOT`, sysroot + deps prefix as the only find roots, host system paths disabled so host x86_64 libs can never leak in). `cmake/ohos-clang18-toolchain.cmake` is the toolchain for FreeCAD itself: upstream `clang-18`/`lld-18` targeting `aarch64-unknown-linux-ohos` with the OHOS sysroot + NDK 15 resource dir (compiler-rt builtins/crt objects), `-unwindlib=none` (libunwind is inside our `libc++_shared.so`), and libc++ 18 headers/libs from `deps/ohos-clang18`. After `hvigorw assembleHap`, `scripts/hap_replace_lib.py` swaps the NDK-15 `libc++_shared.so` that hvigor bundles for the libc++ 18 runtime before signing.

### Native bridge — `libfreecad_napi.so` (`harmony/entry/src/main/cpp/`)

- `bridge_core.cpp` (C ABI: `fc_abi_version`, `fc_init`, `fc_run_python`, `fc_model_primitive`, `fc_export_model`, `fc_info`, `fc_free`) embeds CPython via `PyConfig`/`Py_InitializeFromConfig` (stdlib from `python311.zip`, `sys.path` = zip + native lib dir + extracted `Mod/Part`, `Mod/Material`, `Ext/freecad`), then runs the embedded `fcbridge` helper module (`python_helpers.h`) on top of real `import FreeCAD, Part`.
- `napi_init.cpp` exposes `initBridge(filesDir)`, `runPython(code)`, `modelPrimitive(kind, paramsJson)`, `exportModel(kind, paramsJson, outDir)`, `info()`, `abiVersion()` to ArkTS.
- Python stdout/stderr (including FreeCAD `App.Console` output, which `MainPy.cpp` redirects into Python's streams) is captured with `io.StringIO` per call and returned as JSON `{ok, output, error}`.
- `modelPrimitive` returns `{ok, volume, area, bbox[6], edges, faces, vertices, solids, tess_vertices, tess_triangles, points[3n], indices[3m]}` computed by `Shape.Volume/Area/BoundBox/tessellate(tolerance)`; `exportModel` writes `freecad_model.step/.stl/.brep` into `filesDir/fc` and reports byte sizes.
- `libfreecad_napi.so` links `libFreeCADBase.so` + `libFreeCADApp.so` from `entry/libs/arm64-v8a` (`RUNPATH=$ORIGIN`); the static `libpython3.11.a` lives inside `libFreeCADBase.so` (single Python runtime, no `libpython` shared object).

### ArkUI workbench (`harmony/entry/src/main/ets/pages/Index.ets`)

- On first launch copies `rawfile/fcpython.tar` (python311.zip + `Mod/Part/**` + `Mod/Material/**` + `Ext/freecad/**`) to `filesDir`, calls `initBridge(filesDir)` and shows the real `FreeCAD.Version()` / Python version / bridge ABI.
- 3D canvas: receives OCCT triangles from `modelPrimitive`, rotates them with touch drag (yaw/pitch), projects orthographically, depth-sorts triangles (painter's algorithm) and fills them with two-sided Lambert shading on ArkUI `Canvas`.
- Controls: Box / Cylinder / Sphere / Cone / Torus with parameter sliders, fillet radius, tessellation tolerance, zoom, boolean op (`fuse` / `cut` / `common` against a partner cylinder), live stats (volume, area, B-rep faces/edges/vertices/solids, bbox, tessellation counts), one-tap STEP+STL+BREP export into the app sandbox.
- FreeCAD Python console: editable snippet text area → `runPython()` → captured output/errors. Default snippet builds a box, cuts a cylinder and prints volume/faces. Typing any FreeCAD Python (`import Sketcher`, `import Mesh`, `FreeCAD.newDocument()`, …) will report the real ImportError for disabled Mods.

## CI workflows

1. `build-fc-deps.yml` (360 min) — sets up the OpenHarmony 5.0.0.71 SDK/CLT, installs `clang-18`/`lld-18`/`llvm-18`, builds Qt 6.8.3 + OCCT + ICU + Boost + Xerces + yaml-cpp + Eigen + FreeType + HarfBuzz + CPython 3.11.9 + the LLVM 18.1.8 libc++ runtime into `work/deps/{ohos,host,qtwork,ohos-clang18}`, packs `fc-ohos-deps-v1.tar.xz` and publishes release `fc-ohos-deps-v1`.
2. `build-freecad-hap.yml` (240 min) — downloads `fc-ohos-deps-v1`, clones FreeCAD `26.3` (+ GSL submodule), applies `patch_freecad.py`, configures (clang-18 + libc++ 18 toolchain) and builds `FreeCADBase FreeCADApp FreeCADMainPy Materials Part`, stages stripped libs into `harmony/entry/libs/arm64-v8a` + `rawfile/fcpython.tar`, runs `hvigorw assembleHap`, swaps `libc++_shared.so` in the unsigned `.hap` for the libc++ 18 runtime, runs `scripts/check_closure.py` (ELF64 AArch64, exact `NEEDED` closure, symbol resolution against payload + OHOS sysroot stubs, required FreeCAD/OCCT/Python symbols), signs with `scripts/ohos_sign.py` (`verify-app`), re-extracts the signed HAP and re-runs the closure check on its contents, and publishes release `v26.3-ohos` with the `.hap` + `SHA256SUMS.txt`. An optional, report-only QEMU arm64 smoke step runs the same bridge under `qemu-aarch64-static` with an Alpine musl loader (see below).

## Verification

CI-verified on the published `.hap` (see workflow logs of the `v26.3-ohos` run):

- Independent verification of the published release asset (downloaded back from Release `v26.3-ohos`, CI run [51683868205](https://github.com/tzhazuma/freecad-harmonyos/actions/runs/51683868205) green): local sha256 `5b5b834c82924817d0c73e24cfde42a00881a7c1ee0a19bdc32d9db4f111608c` == GitHub API asset `digest` == Release `SHA256SUMS.txt` entry.
- Local `hap-sign-tool.jar verify-app` (Java 21): `verify-app success` (rc 0).
- Unpacked archive has 68 entries including `ets/modules.abc` and `resources/rawfile/fcpython.tar`, plus `libs/arm64-v8a/` (`Part.so` 9.57 MB, `libFreeCADBase.so` 45.25 MB, `libFreeCADApp.so` 6.39 MB, `FreeCAD.so`, `Materials.so`, `libfreecad_napi.so`, 48 `libTK*.so.7.9` OCCT toolkits, `libQt6Core/Xml/Network/Concurrent.so.6`, `libc++_shared.so`). An independent local audit of all 59 shared libraries confirmed **100% ELF64 AArch64** and **0 unpackaged/missing `NEEDED` entries** (every `NEEDED` resolves to a bundled library or an OpenHarmony sysroot library).

## Honest limits

- This is the **FreeCAD non-GUI core + Part/OCCT modeling engine and Python bridge** wrapped in an ArkUI app — it is **not** the FreeCAD Qt desktop GUI (no Qt Widgets, Coin3D, Sketcher/PartDesign GUI, TechDraw, FEM, Mesh workbench, etc.). Model types available from Python are those of Base/App/Part/Materials.
- **Not tested on a physical HarmonyOS device or emulator.** The HAP was cross-compiled, linked, closure-checked and signed offline; the ArkUI page and NAPI module compile with the OpenHarmony 5.0 (API 12) toolchain (`hvigorw assembleHap` BUILD SUCCESSFUL) and the native bridge's runtime execution has NOT been verified: the optional QEMU smoke step in CI run `51683868205` was **skipped** because `qemu-aarch64-static` was unavailable on the runner (so no runtime execution occurred even under QEMU; verification is static ELF/`NEEDED`/symbol/closure and signature checks only), and on-device runtime behaviour (SELinux, musl/OHOS `dlopen` behaviour, `getRawFileContentSync` memory use for the ~5 MB `fcpython.tar`, etc.) is unverified.
- Signing uses the public OpenHarmony debug/application materials (`signing/`), which are only suitable for sideloading on debug/dev OpenHarmony builds; the profile is a released-profile template bound to bundle `org.freecad.harmonyos`.
- Python is statically linked into `libFreeCADBase.so`; the stdlib is provided via `zipimport` (`python311.zip`) + extracted pure-Python Mod trees. Extension modules that were not built into the static CPython (`_socket`, `_ssl`, `_sqlite3`, `_ctypes`, …) are not available; `encodings`/`io`/`zlib`/`json`/`re`/`math`/`datetime`/`pickle` are.
- `Part.makeWireString()` FreeType text is compiled in (FreeType+HarfBuzz static), but no fonts are bundled in the HAP.
- Git submodules other than `src/3rdParty/GSL` (`coin`, `pivy`, `AddonManager`, `OndselSolver`) are not initialized; the corresponding modules are disabled.
- HAP size is dominated by OCCT shared toolkits and QtCore/Xml (`libQt6Gui` is not packaged).
- Upstream Qt patch (`patches/qtbase-6.8.3-ohos.patch`) and the qtbase build script are copied from the `tzhazuma/qt6-openharmony` repository (Qt is LGPLv3/GPLv3/commercial); FreeCAD is LGPL-2.1-or-later; OpenCASCADE is LGPL-2.1 with exception; CPython is PSF-2.0.

## Repository layout

```
.github/workflows/build-fc-deps.yml    dependency prefix build + release fc-ohos-deps-v1
.github/workflows/build-freecad-hap.yml FreeCAD build + .hap + verify + release v26.3-ohos
cmake/ohos-aarch64-toolchain.cmake     CMake toolchain for deps (OHOS NDK clang 15, aarch64 musl)
cmake/ohos-clang18-runtimes.cmake      toolchain for the libc++ 18 runtimes (clang-18, OHOS musl)
cmake/ohos-clang18-toolchain.cmake     toolchain for FreeCAD itself (clang-18 + libc++ 18, C++23)
qt/build-qtbase-ohos.sh                Qt 6.8.3 host+cross build recipe (tzhazuma/qt6-openharmony)
patches/qtbase-6.8.3-ohos.patch        qtbase OHOS port patch (same source)
toolchains/ohos-aarch64-toolchain.cmake toolchain file used by the Qt recipe
scripts/build-deps-ohos.sh             builds all cross deps (stages: qt freetype harfbuzz occt icu boost xerces yamlcpp eigen python libcxx18 package)
scripts/patch_occt.py                  OCCT 7.9.3 OHOS tweak (Visualization -> TKService+TKV3d)
scripts/build-freecad-ohos.sh          FreeCAD source/config/build/stage/payload/verify/manifest stages
scripts/patch_freecad.py               FreeCAD 26.3 OHOS patches (idempotent)
scripts/make_payload.py                rawfile/fcpython.tar (python311.zip + Mod/Part + Mod/Material + Ext/freecad)
scripts/hap_replace_lib.py             swaps libc++_shared.so inside the unsigned .hap for libc++ 18
scripts/check_closure.py               ELF64 AArch64 + NEEDED closure + symbol resolution + key symbols
scripts/smoke_main.cpp                 standalone smoke runner for the optional QEMU check
scripts/ohos_sign.py, scripts/setup_ohos_toolchain.py, signing/  (from tzhazuma/harmonyos-ports)
harmony/                               OpenHarmony stage-model app (ArkTS + NAPI + CMake)
```
