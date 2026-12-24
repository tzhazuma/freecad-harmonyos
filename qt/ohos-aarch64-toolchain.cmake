# CMake toolchain file for cross-compiling Qt 6.8.3 (qtbase) for OpenHarmony 5.0 (API 12)
# target triple: aarch64-unknown-linux-ohos (musl, Clang 15).
#
# Environment:
#   OHOS_NDK_ROOT  Directory containing the OpenHarmony NDK `llvm/` and `sysroot/`
#                  directories (e.g. <sdk>/native). Alternatively point OHOS_SDK_ROOT at
#                  a directory that has `native/sysroot` (auto-detected below).

set(_qt_ohos_ndk "")

if(DEFINED ENV{OHOS_NDK_ROOT} AND NOT "$ENV{OHOS_NDK_ROOT}" STREQUAL "")
    set(_qt_ohos_ndk "$ENV{OHOS_NDK_ROOT}")
elseif(DEFINED ENV{OHOS_SDK_ROOT} AND NOT "$ENV{OHOS_SDK_ROOT}" STREQUAL "")
    if(EXISTS "$ENV{OHOS_SDK_ROOT}/native/sysroot")
        set(_qt_ohos_ndk "$ENV{OHOS_SDK_ROOT}/native")
    elseif(EXISTS "$ENV{OHOS_SDK_ROOT}/sysroot")
        set(_qt_ohos_ndk "$ENV{OHOS_SDK_ROOT}")
    endif()
endif()

if("${_qt_ohos_ndk}" STREQUAL "")
    message(FATAL_ERROR
        "OpenHarmony NDK not found. Set OHOS_NDK_ROOT to the directory that contains "
        "llvm/ and sysroot/ (for example <OHOS_SDK>/native), or OHOS_SDK_ROOT to the "
        "unpacked SDK component directory.")
endif()

set(OHOS_NDK_ROOT "${_qt_ohos_ndk}" CACHE PATH "OpenHarmony NDK root (contains llvm/ and sysroot/)")
set(OHOS_LLVM_BIN "${OHOS_NDK_ROOT}/llvm/bin")
set(OHOS_SYSROOT "${OHOS_NDK_ROOT}/sysroot")

if(NOT EXISTS "${OHOS_LLVM_BIN}/aarch64-unknown-linux-ohos-clang++")
    message(FATAL_ERROR "OHOS clang++ not found in ${OHOS_LLVM_BIN}")
endif()
if(NOT EXISTS "${OHOS_SYSROOT}/usr/include/EGL/egl.h")
    message(FATAL_ERROR "OHOS sysroot headers not found in ${OHOS_SYSROOT}")
endif()

set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_SYSROOT "${OHOS_SYSROOT}")

set(CMAKE_C_COMPILER "${OHOS_LLVM_BIN}/aarch64-unknown-linux-ohos-clang" CACHE FILEPATH "" FORCE)
set(CMAKE_CXX_COMPILER "${OHOS_LLVM_BIN}/aarch64-unknown-linux-ohos-clang++" CACHE FILEPATH "" FORCE)
set(CMAKE_C_COMPILER_TARGET aarch64-unknown-linux-ohos CACHE STRING "" FORCE)
set(CMAKE_CXX_COMPILER_TARGET aarch64-unknown-linux-ohos CACHE STRING "" FORCE)

set(CMAKE_AR "${OHOS_LLVM_BIN}/llvm-ar" CACHE FILEPATH "" FORCE)
set(CMAKE_RANLIB "${OHOS_LLVM_BIN}/llvm-ranlib" CACHE FILEPATH "" FORCE)
set(CMAKE_NM "${OHOS_LLVM_BIN}/llvm-nm" CACHE FILEPATH "" FORCE)
set(CMAKE_OBJCOPY "${OHOS_LLVM_BIN}/llvm-objcopy" CACHE FILEPATH "" FORCE)
set(CMAKE_STRIP "${OHOS_LLVM_BIN}/llvm-strip" CACHE FILEPATH "" FORCE)
set(CMAKE_LINKER "${OHOS_LLVM_BIN}/ld.lld" CACHE FILEPATH "" FORCE)

set(CMAKE_FIND_ROOT_PATH "${OHOS_SYSROOT}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
# PACKAGE search is also left open to CMAKE_PREFIX_PATH so that an installed cross-built Qt
# (Qt6Config.cmake) can be found via -DCMAKE_PREFIX_PATH=<qt-install-prefix>; host tools are
# always addressed explicitly through -DQT_HOST_PATH.
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE BOTH)

# Signal to qtbase/cmake/QtPlatformSupport.cmake that this is an OHOS build. The compiler
# target triple also contains "ohos"; this makes it explicit for CMake code that does not
# look at compiler targets.
set(OHOS ON CACHE BOOL "Building for OpenHarmony (OHOS)")

# OpenHarmony uses libc++ (libc++_shared.so is bundled by the application) and musl libc.
set(ANDROID_ABI arm64-v8a) # harmless; not used
