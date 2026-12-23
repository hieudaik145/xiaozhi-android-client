cmake_minimum_required(VERSION 3.22.1)
project(robotai_vad LANGUAGES C CXX)
set(web third_party/webrtc)
set(spl ${web}/common_audio/signal_processing)
set(vad ${web}/common_audio/vad)

set(robotai_vad_sources
    robotai_vad.c
    ${vad}/vad_core.c
    ${vad}/vad_filterbank.c
    ${vad}/vad_gmm.c
    ${vad}/vad_sp.c
    ${vad}/webrtc_vad.c
    ${spl}/cross_correlation.c
    ${spl}/division_operations.c
    ${spl}/downsample_fast.c
    ${spl}/energy.c
    ${spl}/get_scaling_square.c
    ${spl}/min_max_operations.c
    ${spl}/resample_48khz.c
    ${spl}/resample_by_2_internal.c
    ${spl}/resample_fractional.c
    ${spl}/spl_init.c
    ${spl}/vector_scaling_operations.c
    ${web}/rtc_base/checks.cc)

# Opt-in test of the exact Android wrapper and vendored source list on a host.
option(ROBOTAI_VAD_HOST_SMOKE "Build the synthetic native VAD parity test" OFF)
if(ROBOTAI_VAD_HOST_SMOKE)
    if(ANDROID)
        message(FATAL_ERROR "ROBOTAI_VAD_HOST_SMOKE needs a host compiler")
    endif()
    enable_testing()
    add_executable(robotai_vad_host_smoke
        tests/robotai_vad_host_smoke.c ${robotai_vad_sources})
    target_include_directories(robotai_vad_host_smoke PRIVATE third_party)
    target_compile_features(robotai_vad_host_smoke PRIVATE c_std_11 cxx_std_14)
    if(WIN32)
        target_compile_definitions(robotai_vad_host_smoke PRIVATE WEBRTC_WIN)
    else()
        target_compile_definitions(robotai_vad_host_smoke PRIVATE WEBRTC_POSIX)
    endif()
    add_test(NAME robotai_vad_host_smoke COMMAND robotai_vad_host_smoke)
    return()
endif()

add_library(robotai_vad SHARED ${robotai_vad_sources})
target_include_directories(robotai_vad PRIVATE third_party)
target_compile_definitions(robotai_vad PRIVATE WEBRTC_POSIX)
target_compile_features(robotai_vad PRIVATE c_std_11 cxx_std_14)
set_target_properties(robotai_vad PROPERTIES
    C_VISIBILITY_PRESET hidden CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON)
target_link_options(robotai_vad PRIVATE
    "-Wl,-z,max-page-size=16384"
    "-Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/exports.map")
set_property(TARGET robotai_vad APPEND PROPERTY
    LINK_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/exports.map")
