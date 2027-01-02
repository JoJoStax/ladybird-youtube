cmake_minimum_required(VERSION 3.23)
project(ladybird_webapps LANGUAGES C)

# Builds the zero-dependency Rust core (ladybird_webapps C-ABI + lb-webapp-builder CLI)
# standalone OR inside upstream Ladybird via: add_subdirectory(UI/WebApps)
find_program(CARGO_EXECUTABLE cargo REQUIRED)

option(LADYBIRD_WEBAPPS_RELEASE "Build ladybird_webapps in release mode" ON)
set(LADYBIRD_WEBAPPS_CARGO_TARGET "" CACHE STRING "Optional Rust target triple (e.g. aarch64-linux-android, x86_64-pc-windows-msvc)")

set(_cargo_profile_dir "debug")
set(_cargo_args "")
if(LADYBIRD_WEBAPPS_RELEASE)
    set(_cargo_profile_dir "release")
    list(APPEND _cargo_args --release)
endif()

set(_cargo_target_dir "${CMAKE_CURRENT_SOURCE_DIR}/target")
if(LADYBIRD_WEBAPPS_CARGO_TARGET)
    list(APPEND _cargo_args --target "${LADYBIRD_WEBAPPS_CARGO_TARGET}")
    set(_cargo_out_dir "${_cargo_target_dir}/${LADYBIRD_WEBAPPS_CARGO_TARGET}/${_cargo_profile_dir}")
else()
    set(_cargo_out_dir "${_cargo_target_dir}/${_cargo_profile_dir}")
endif()

if(WIN32)
    set(_lb_static_lib "${_cargo_out_dir}/ladybird_webapps.lib")
    set(_lb_cli_bin "${_cargo_out_dir}/lb-webapp-builder.exe")
else()
    set(_lb_static_lib "${_cargo_out_dir}/libladybird_webapps.a")
    set(_lb_cli_bin "${_cargo_out_dir}/lb-webapp-builder")
endif()

add_custom_command(
    OUTPUT "${_lb_static_lib}" "${_lb_cli_bin}"
    COMMAND "${CARGO_EXECUTABLE}" build ${_cargo_args}
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
    COMMENT "Building ladybird_webapps (Rust zero-dependency multiplatform core)"
    USES_TERMINAL
)

add_custom_target(ladybird_webapps_cargo ALL DEPENDS "${_lb_static_lib}" "${_lb_cli_bin}")

add_library(ladybird_webapps STATIC IMPORTED GLOBAL)
add_dependencies(ladybird_webapps ladybird_webapps_cargo)
set_target_properties(ladybird_webapps PROPERTIES
    IMPORTED_LOCATION "${_lb_static_lib}"
    INTERFACE_INCLUDE_DIRECTORIES "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

if(UNIX AND NOT APPLE)
    target_link_libraries(ladybird_webapps INTERFACE pthread dl m)
endif()
