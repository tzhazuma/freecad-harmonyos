cmake_minimum_required(VERSION 3.5.0)
project(freecad_napi)
set(CMAKE_CXX_STANDARD 17)
set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})
set(FREECAD_PREBUILT ${CMAKE_CURRENT_SOURCE_DIR}/../../../libs/arm64-v8a)
# CPython 3.11.9 headers from the cross-built dependency prefix (extracted at <repo>/work/deps
# by the CI workflow; override with -DFREECAD_PYTHON_INCLUDE=... if needed).
if(NOT DEFINED FREECAD_PYTHON_INCLUDE)
    set(FREECAD_PYTHON_INCLUDE ${CMAKE_CURRENT_SOURCE_DIR}/../../../../../work/deps/ohos/include/python3.11)
endif()
include_directories(${NATIVERENDER_ROOT_PATH} ${FREECAD_PYTHON_INCLUDE})

# libfreecad_napi.so: ArkUI NAPI glue (napi_init.cpp) + C bridge that embeds the real
# cross-compiled CPython 3.11.9 + FreeCAD 26.3 App/Part (OCCT 7.9.3).
# Python C API symbols are exported by the prebuilt libFreeCADBase.so (static libpython3.11.a
# linked into it); FreeCAD/Part/OCCT/Qt .so files live next to us in libs/arm64-v8a.
add_library(freecad_napi SHARED napi_init.cpp bridge_core.cpp)

target_link_libraries(freecad_napi PUBLIC
    libace_napi.z.so
    libhilog_ndk.z.so
    dl
    m)

target_link_libraries(freecad_napi PUBLIC
    ${FREECAD_PREBUILT}/libFreeCADBase.so
    ${FREECAD_PREBUILT}/libFreeCADApp.so)

target_link_options(freecad_napi PRIVATE "-Wl,-rpath,$ORIGIN" "-Wl,--allow-shlib-undefined")
set_target_properties(freecad_napi PROPERTIES
    BUILD_RPATH "$ORIGIN"
    INSTALL_RPATH "$ORIGIN"
    LIBRARY_OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
