# CMake toolchain for cross-building FreeCAD + its dependencies for OpenHarmony 5.0 (API 12)
# target triple aarch64-unknown-linux-ohos (musl libc, OHOS NDK clang, libc++).
#
# Environment:
#   OHOS_NDK_ROOT  directory containing llvm/ and sysroot/ (e.g. <sdk>/12/native)
#   OHOS_DEPS_PREFIX (optional) cross-built dependency prefix (added to find root path)

set(_ohos_ndk "$ENV{OHOS_NDK_ROOT}")
if("${_ohos_ndk}" STREQUAL "" AND DEFINED ENV{OHOS_SDK_ROOT})
    if(EXISTS "$ENV{OHOS_SDK_ROOT}/native/sysroot")
        set(_ohos_ndk "$ENV{OHOS_SDK_ROOT}/native")
    endif()
endif()
if("${_ohos_ndk}" STREQUAL "")
    message(FATAL_ERROR "OHOS_NDK_ROOT must point at the OpenHarmony NDK dir containing llvm/ and sysroot/")
endif()

set(OHOS_NDK_ROOT "${_ohos_ndk}" CACHE PATH "" FORCE)
set(OHOS_LLVM_BIN "${OHOS_NDK_ROOT}/llvm/bin")
set(OHOS_SYSROOT "${OHOS_NDK_ROOT}/sysroot")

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

# Never let find_library()/find_path()/find_package() pick up host /usr/lib/x86_64-linux-gnu
# libraries or headers: drop CMake's system prefix paths (PATH itself stays usable for
# find_program, e.g. ninja/git). Host libs can then only be found through explicit
# CMAKE_PREFIX_PATH / OHOS_DEPS_PREFIX entries that point at our cross-built prefix.
set(CMAKE_FIND_USE_CMAKE_SYSTEM_PATH OFF)
list(APPEND CMAKE_FIND_ROOT_PATH "${OHOS_SYSROOT}")
list(APPEND CMAKE_LIBRARY_PATH "${OHOS_SYSROOT}/usr/lib/aarch64-linux-ohos" "${OHOS_SYSROOT}/lib/aarch64-linux-ohos")
list(APPEND CMAKE_INCLUDE_PATH "${OHOS_SYSROOT}/usr/include")
if(DEFINED ENV{OHOS_DEPS_PREFIX} AND NOT "$ENV{OHOS_DEPS_PREFIX}" STREQUAL "")
    list(APPEND CMAKE_FIND_ROOT_PATH "$ENV{OHOS_DEPS_PREFIX}")
    list(APPEND CMAKE_PREFIX_PATH "$ENV{OHOS_DEPS_PREFIX}")
endif()
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY BOTH)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE BOTH)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE BOTH)

# Signal OHOS to project CMake code (FreeCAD SetupBoost: no separate -lpthread needed on musl).
set(OHOS ON CACHE BOOL "Building for OpenHarmony" FORCE)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
