# Toolchain used to build the LLVM 18 runtimes (libc++ / libc++abi / libunwind) for
# OpenHarmony aarch64 musl with Ubuntu's upstream clang-18 (FreeCAD 26.3 needs C++23
# std::format, which the OHOS SDK's clang/libc++ 15 does not provide).
#
# The OHOS NDK's own clang resource dir (compiler-rt builtins + crtbegin/crtend) is
# reused via -resource-dir; -unwindlib=none because libunwind is linked statically into
# libc++abi (part of libc++_shared.so).
set(OHOS_NDK_ROOT "$ENV{OHOS_NDK_ROOT}" CACHE PATH "" FORCE)
set(OHOS_SYSROOT "${OHOS_NDK_ROOT}/sysroot")
set(OHOS_RESOURCE_DIR "${OHOS_NDK_ROOT}/llvm/lib/clang/15.0.4")

set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_SYSROOT "${OHOS_SYSROOT}")
set(CMAKE_C_COMPILER clang-18 CACHE FILEPATH "" FORCE)
set(CMAKE_CXX_COMPILER clang++-18 CACHE FILEPATH "" FORCE)
set(CMAKE_C_COMPILER_TARGET aarch64-unknown-linux-ohos CACHE STRING "" FORCE)
set(CMAKE_CXX_COMPILER_TARGET aarch64-unknown-linux-ohos CACHE STRING "" FORCE)
set(CMAKE_AR llvm-ar-18 CACHE FILEPATH "" FORCE)
set(CMAKE_RANLIB llvm-ranlib-18 CACHE FILEPATH "" FORCE)
set(CMAKE_NM llvm-nm-18 CACHE FILEPATH "" FORCE)
set(CMAKE_OBJCOPY llvm-objcopy-18 CACHE FILEPATH "" FORCE)
set(CMAKE_STRIP llvm-strip-18 CACHE FILEPATH "" FORCE)

set(_ohos_rt_ldirs "-L${OHOS_SYSROOT}/usr/lib/aarch64-linux-ohos")
if(DEFINED ENV{OHOS_LIBCXX18_PREFIX} AND NOT "$ENV{OHOS_LIBCXX18_PREFIX}" STREQUAL "")
    list(APPEND _ohos_rt_ldirs "-L$ENV{OHOS_LIBCXX18_PREFIX}/lib")
endif()
string(REPLACE ";" " " _ohos_rt_ldirs_str "${_ohos_rt_ldirs}")
set(_ohos_rt_flags "--sysroot=${OHOS_SYSROOT} -resource-dir=${OHOS_RESOURCE_DIR} -unwindlib=none -fuse-ld=lld ${_ohos_rt_ldirs_str} -Wl,-z,max-page-size=16384")
set(CMAKE_C_FLAGS_INIT "${_ohos_rt_flags}")
set(CMAKE_CXX_FLAGS_INIT "${_ohos_rt_flags}")
# .S files (libunwind assembly) need the target triple explicitly, otherwise the host default
# (x86_64) is used and the objects are rejected as incompatible with aarch64linux.
set(CMAKE_ASM_FLAGS_INIT "--target=aarch64-unknown-linux-ohos ${_ohos_rt_flags}")
set(CMAKE_EXE_LINKER_FLAGS_INIT "")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "")
set(CMAKE_MODULE_LINKER_FLAGS_INIT "")
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
