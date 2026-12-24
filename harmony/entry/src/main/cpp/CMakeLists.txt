cmake_minimum_required(VERSION 3.5.0)
project(freecad_napi)
set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})
set(FREECAD_PREBUILT ${CMAKE_CURRENT_SOURCE_DIR}/../../../libs/arm64-v8a)
include_directories(${NATIVERENDER_ROOT_PATH})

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
