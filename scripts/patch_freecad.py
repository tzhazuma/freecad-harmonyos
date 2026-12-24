#!/usr/bin/env python3
"""Apply the OpenHarmony cross-build patches to a FreeCAD 26.3 source tree.

Idempotent: running it twice is a no-op. Every patch is a tiny, targeted text edit; the
script fails loudly if an expected anchor is missing (so a source/tag change cannot
silently skip a patch).

Usage: patch_freecad.py <freecad_src_dir>
"""
import sys
from pathlib import Path

PATCHES = []


def patch(rel, old, new, label):
    PATCHES.append((rel, old, new, label))


# 1. musl/OHOS has no separate libpthread; the NDK provides a stub archive but FreeCAD's
#    SetupBoost only distinguishes UNIX/APPLE. OHOS is set by cmake/ohos-aarch64-toolchain.cmake.
patch(
    "cMake/FreeCAD_Helpers/SetupBoost.cmake",
    "    if(UNIX AND NOT APPLE)\n        # Boost.Thread 1.67+ headers reference pthread_condattr_*\n        list(APPEND Boost_LIBRARIES pthread)\n    endif()\n",
    "    if(UNIX AND NOT APPLE AND NOT OHOS)\n        # Boost.Thread 1.67+ headers reference pthread_condattr_*\n        list(APPEND Boost_LIBRARIES pthread)\n    endif()\n",
    "SetupBoost: skip -lpthread on OHOS musl",
)

# 2. Static ICU: pull libicudata in explicitly (FindICU has no transitive data component for
#    static archives).
patch(
    "CMakeLists.txt",
    "find_package(ICU REQUIRED COMPONENTS uc i18n)\n",
    "find_package(ICU REQUIRED COMPONENTS uc i18n data)\n",
    "top-level: ICU data component for static libicu",
)

# 3. Non-GUI build has no Qt LinguistTools (qtbase only): guard the translation resource
#    generation in App so BUILD_GUI=OFF configures without qt_find_and_add_translation().
patch(
    "src/App/CMakeLists.txt",
    "# auto-generate resource file with all available translations\n"
    "set (FreeCADApp_TR_QRC ${CMAKE_CURRENT_BINARY_DIR}/Resources/App_translation.qrc)\n"
    "qt_find_and_add_translation(QM_SRCS \"Resources/translations/*_*.ts\"\n"
    "    ${CMAKE_CURRENT_BINARY_DIR}/Resources/translations)\n"
    "qt_find_and_add_translation(QM_SRCS \"${CMAKE_SOURCE_DIR}/src/Base/Resources/translations/*_*.ts\"\n"
    "    ${CMAKE_CURRENT_BINARY_DIR}/Resources/translations)\n"
    "qt_create_resource_file(${FreeCADApp_TR_QRC} ${QM_SRCS})\n"
    "qt_add_resources(FreeCADApp_QRC_SRCS\n"
    "    ${FreeCADApp_TR_QRC}\n"
    "    OPTIONS ${FREECAD_RCC_OPTIONS}\n"
    ")\n",
    "# auto-generate resource file with all available translations (skipped when Qt LinguistTools\n"
    "# is unavailable, e.g. OHOS non-GUI build against qtbase only)\n"
    "set (FreeCADApp_TR_QRC ${CMAKE_CURRENT_BINARY_DIR}/Resources/App_translation.qrc)\n"
    "if(COMMAND qt_find_and_add_translation)\n"
    "qt_find_and_add_translation(QM_SRCS \"Resources/translations/*_*.ts\"\n"
    "    ${CMAKE_CURRENT_BINARY_DIR}/Resources/translations)\n"
    "qt_find_and_add_translation(QM_SRCS \"${CMAKE_SOURCE_DIR}/src/Base/Resources/translations/*_*.ts\"\n"
    "    ${CMAKE_CURRENT_BINARY_DIR}/Resources/translations)\n"
    "qt_create_resource_file(${FreeCADApp_TR_QRC} ${QM_SRCS})\n"
    "qt_add_resources(FreeCADApp_QSRC_SRCS\n"
    "    ${FreeCADApp_TR_QRC}\n"
    "    OPTIONS ${FREECAD_RCC_OPTIONS}\n"
    ")\n"
    "set(FreeCADApp_QRC_SRCS ${FreeCADApp_QSRC_SRCS})\n"
    "else()\n"
    "set(FreeCADApp_QRC_SRCS \"\")\n"
    "endif()\n",
    "App: guard Qt translation macro call when LinguistTools is absent",
)

# 4. OpenHarmony apps run as an anonymous app uid without a /etc/passwd entry; let HOME win.
patch(
    "src/App/Application.cpp",
    "QString getUserHome()\n{\n    QString path;\n#if defined(FC_OS_LINUX) || defined(FC_OS_CYGWIN) || defined(FC_OS_BSD) || defined(FC_OS_MACOSX)\n",
    "QString getUserHome()\n{\n    QString path;\n    if (const char* envHome = std::getenv(\"HOME\"); envHome && *envHome) {\n        return QString::fromUtf8(envHome);\n    }\n#if defined(FC_OS_LINUX) || defined(FC_OS_CYGWIN) || defined(FC_OS_BSD) || defined(FC_OS_MACOSX)\n",
    "Application: honour $HOME before getpwuid_r (OHOS has no passwd entry)",
)

# 5. FreeCAD derives its home path (and thus <home>/Mod) from dirname(dirname(FreeCAD.so)).
#    In a .hap the native libs live in a read-only directory, so the bridge sets
#    FREECAD_HOME_PATH to the app's writable files dir (Mod/Part, Ext/freecad extracted there).
patch(
    "src/App/ApplicationDirectories.cpp",
    "fs::path ApplicationDirectories::findHomePath(const char* sCall)\n{\n    // We have three ways to start this application either use one of the two executables or\n"
    "    // import the FreeCAD.so module from a running Python session. In the latter case the\n    // Python interpreter is already initialized.\n",
    "fs::path ApplicationDirectories::findHomePath(const char* sCall)\n{\n    if (const char* fcHome = std::getenv(\"FREECAD_HOME_PATH\"); fcHome && *fcHome) {\n        std::string h(fcHome);\n        if (h.back() != '/') {\n            h += '/';\n        }\n        return Base::FileInfo::stringToPath(h);\n    }\n    // We have three ways to start this application either use one of the two executables or\n"
    "    // import the FreeCAD.so module from a running Python session. In the latter case the\n    // Python interpreter is already initialized.\n",
    "ApplicationDirectories: FREECAD_HOME_PATH override for read-only .hap lib dir",
)


def main():
    if len(sys.argv) != 2:
        print("usage: patch_freecad.py <freecad_src_dir>", file=sys.stderr)
        return 2
    root = Path(sys.argv[1])
    if not (root / "CMakeLists.txt").is_file():
        print(f"not a FreeCAD source tree: {root}", file=sys.stderr)
        return 2
    applied = 0
    for rel, old, new, label in PATCHES:
        p = root / rel
        if not p.is_file():
            print(f"ERROR missing file {rel}", file=sys.stderr)
            return 1
        s = p.read_text(encoding="utf-8", errors="surrogateescape")
        if new in s and old not in s:
            print(f"already patched: {label}")
            continue
        if old not in s:
            print(f"ERROR anchor not found for patch: {label} ({rel})", file=sys.stderr)
            return 1
        s = s.replace(old, new, 1)
        p.write_text(s, encoding="utf-8", errors="surrogateescape")
        applied += 1
        print(f"patched: {label}")
    print(f"patch_freecad: {applied} patch(es) applied, {len(PATCHES) - applied} already present")
    return 0


if __name__ == "__main__":
    sys.exit(main())
