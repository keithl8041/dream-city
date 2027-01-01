cmake_minimum_required(VERSION 3.25)
project(DreamCity CXX RC)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
find_program(FXC fxc REQUIRED HINTS "$ENV{FXC_DIR}")

set(SD ${CMAKE_SOURCE_DIR}/shaders)
set(GEN ${CMAKE_BINARY_DIR}/gen)
file(MAKE_DIRECTORY ${GEN})
# name | file | entry | profile   (keep in step with kShaders in renderer.cpp)
set(SHADERS
  "occluderVS|occluder|main|vs_5_0" "fullVS|final|FullVS|vs_5_0"
  "layoutCS|layout|main|cs_5_0" "structureCS|structure|main|cs_5_0" "trafficCS|traffic|main|cs_5_0"
  "groundCS|ground|main|cs_5_0" "effectsCS|effects|main|cs_5_0" "detailCS|detail|main|cs_5_0" "lifeCS|life|main|cs_5_0"
  "resolvePS|final|ResolvePS|ps_5_0" "mistPS|mist|main|ps_5_0" "feedbackPS|feedback|main|ps_5_0"
  "downPS|bloom|DownPS|ps_5_0" "upPS|bloom|UpPS|ps_5_0" "finalPS|final|main|ps_5_0"
  "wallPS|wall|main|ps_5_0" "idPS|occluder|IdPS|ps_5_0"
  "reliefVS|relief|main|vs_5_0" "reliefCS|relief|ListCS|cs_5_0")
foreach(S ${SHADERS})
  string(REPLACE "|" ";" P ${S})
  list(GET P 0 N)
  list(GET P 1 F)
  list(GET P 2 EN)
  list(GET P 3 PR)
  set(DEF)
  if(EN STREQUAL "ListCS")
    set(DEF /DLISTING=1)
  endif()
  add_custom_command(OUTPUT ${GEN}/${N}.h
    COMMAND ${FXC} /nologo /O3 ${DEF} /T ${PR} /E ${EN} /Vn g_${N} /Fh ${GEN}/${N}.h ${SD}/${F}.hlsl
    DEPENDS ${SD}/${F}.hlsl ${SD}/common.hlsli ${SD}/splat.hlsli ${SD}/walls.hlsli VERBATIM)
  list(APPEND HEADERS ${GEN}/${N}.h)
endforeach()

add_executable(DreamCity WIN32 src/main.cpp src/renderer.cpp src/director.cpp src/app.rc ${HEADERS})
target_include_directories(DreamCity PRIVATE ${GEN})
target_compile_definitions(DreamCity PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN SHADER_DIR=L"${SD}/")
target_compile_options(DreamCity PRIVATE /W4 /utf-8 /MP)
target_link_options(DreamCity PRIVATE /MANIFEST:NO)
target_link_libraries(DreamCity PRIVATE d3d11 dxgi dxguid windowscodecs ole32 user32 gdi32 shell32)
set_target_properties(DreamCity PROPERTIES SUFFIX ".scr")
