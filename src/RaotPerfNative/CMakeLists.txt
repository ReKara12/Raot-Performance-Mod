cmake_minimum_required(VERSION 3.24)
project(RaotPerfNative LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded")  # static CRT, no runtime install needed

add_library(RaotPerfNative SHARED src/perf.cpp src/upd.cpp src/exports.def)
target_compile_definitions(RaotPerfNative PRIVATE WIN32_LEAN_AND_MEAN NOMINMAX UNICODE _UNICODE)
target_link_libraries(RaotPerfNative PRIVATE user32 psapi)
set_target_properties(RaotPerfNative PROPERTIES OUTPUT_NAME RaotPerfNative)
