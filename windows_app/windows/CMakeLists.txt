# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(jiemei_windows LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "jiemei_windows")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100" /utf-8)
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
# Read generated rules without executing the upstream Windows downloader.
# Keep every other plugin rule intact; only sodium's tiny registration shim
# is vendored. Its library is fetched below with an exact upstream digest.
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/flutter/generated_plugins.cmake" JIEMEI_PLUGIN_RULES)
string(REPLACE
  [=[add_subdirectory(flutter/ephemeral/.plugin_symlinks/${plugin}/windows plugins/${plugin})]=]
  [=[if("${plugin}" STREQUAL "sodium_libs")
    add_subdirectory(third_party/sodium_libs_windows plugins/sodium_verified)
  else()
    add_subdirectory(flutter/ephemeral/.plugin_symlinks/${plugin}/windows plugins/${plugin})
  endif()]=]
  JIEMEI_SAFE_PLUGIN_RULES "${JIEMEI_PLUGIN_RULES}")
if(JIEMEI_PLUGIN_RULES STREQUAL JIEMEI_SAFE_PLUGIN_RULES)
  message(FATAL_ERROR "Flutter plugin rules changed; review verified sodium integration")
endif()
file(WRITE "${CMAKE_BINARY_DIR}/jiemei_verified_plugins.cmake" "${JIEMEI_SAFE_PLUGIN_RULES}")
include("${CMAKE_BINARY_DIR}/jiemei_verified_plugins.cmake")

# sodium_libs 3.4.6 bundles by compiler toolset; VS18 uses v145, while the
# upstream artifact only has v142/v143. Its Windows downloader also depends
# on inherited PowerShell modules. Bundle the verified upstream C ABI DLL
# explicitly instead of repairing the shared Pub cache or weakening checks.
set(JIEMEI_SODIUM_DIR "${CMAKE_BINARY_DIR}/verified-libsodium")
set(JIEMEI_SODIUM_ZIP "${JIEMEI_SODIUM_DIR}/libsodium-1.0.20-msvc.zip")
file(MAKE_DIRECTORY "${JIEMEI_SODIUM_DIR}")
file(DOWNLOAD
  "https://download.libsodium.org/libsodium/releases/libsodium-1.0.20-stable-msvc.zip"
  "${JIEMEI_SODIUM_ZIP}"
  EXPECTED_HASH SHA256=ebaa204fdfcedc51dc1ee1bbd03c8d552a14b3372f87f94e44c71a8533f77df4
  TLS_VERIFY ON TIMEOUT 90)
execute_process(COMMAND "${CMAKE_COMMAND}" -E tar xf "${JIEMEI_SODIUM_ZIP}"
  WORKING_DIRECTORY "${JIEMEI_SODIUM_DIR}" RESULT_VARIABLE JIEMEI_SODIUM_EXTRACT)
if(NOT JIEMEI_SODIUM_EXTRACT EQUAL 0)
  message(FATAL_ERROR "Verified libsodium extraction failed")
endif()
set(JIEMEI_SODIUM_DLL "${JIEMEI_SODIUM_DIR}/libsodium/x64/Release/v143/dynamic/libsodium.dll")
file(SHA256 "${JIEMEI_SODIUM_DLL}" JIEMEI_SODIUM_HASH)
if(NOT JIEMEI_SODIUM_HASH STREQUAL "bc857fdfeb05237142c611c9de0109f70f77380fadd759fd428b13d70de8e242")
  message(FATAL_ERROR "Bundled libsodium DLL digest mismatch")
endif()
list(FILTER PLUGIN_BUNDLED_LIBRARIES EXCLUDE REGEX "/libsodium[.]dll$")
list(APPEND PLUGIN_BUNDLED_LIBRARIES "${JIEMEI_SODIUM_DLL}")


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
