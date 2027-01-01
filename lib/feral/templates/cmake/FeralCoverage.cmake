# Native coverage target. The only script-mode entry is an internal counter
# reset, using this same module; no standalone project helper is required.
if(CMAKE_SCRIPT_MODE_FILE)
  cmake_minimum_required(VERSION 3.31.6)
  if(NOT DEFINED FERAL_COVERAGE_RESET_BUILD OR NOT IS_DIRECTORY "${FERAL_COVERAGE_RESET_BUILD}")
    message(FATAL_ERROR "Counter reset is internal to the coverage target")
  endif()
  file(REAL_PATH "${FERAL_COVERAGE_RESET_BUILD}" _build)
  file(REAL_PATH "${CMAKE_CURRENT_LIST_DIR}/.." _source)
  cmake_path(IS_PREFIX _build "${_source}" NORMALIZE _contains_source)
  if(_contains_source OR NOT EXISTS "${_build}/CMakeCache.txt")
    message(FATAL_ERROR "Coverage requires a separate configured build directory")
  endif()
  file(STRINGS "${_build}/CMakeCache.txt" _home REGEX "^CMAKE_HOME_DIRECTORY:INTERNAL=")
  file(STRINGS "${_build}/CMakeCache.txt" _cache_dir REGEX "^CMAKE_CACHEFILE_DIR:INTERNAL=")
  file(STRINGS "${_build}/CMakeCache.txt" _enabled REGEX "^FERAL_COVERAGE:BOOL=ON$")
  if(NOT _home OR NOT _cache_dir OR NOT _enabled)
    message(FATAL_ERROR "Not an instrumented CMake build")
  endif()
  string(REGEX REPLACE "^CMAKE_HOME_DIRECTORY:INTERNAL=" "" _home "${_home}")
  string(REGEX REPLACE "^CMAKE_CACHEFILE_DIR:INTERNAL=" "" _cache_dir "${_cache_dir}")
  file(REAL_PATH "${_home}" _home)
  file(REAL_PATH "${_cache_dir}" _cache_dir)
  if(NOT _home STREQUAL _source OR NOT _cache_dir STREQUAL _build)
    message(FATAL_ERROR "Coverage build cache does not belong to this project")
  endif()
  if(IS_SYMLINK "${_build}/coverage")
    message(FATAL_ERROR "Refusing symlinked coverage report directory")
  endif()
  # CMP0009 is NEW: do not follow symbolic-link directories.
  file(GLOB_RECURSE _counters LIST_DIRECTORIES false "${_build}/*.gcda")
  if(_counters)
    file(REMOVE ${_counters})
  endif()
  file(REMOVE "${_build}/coverage/index.html" "${_build}/coverage/cobertura.xml")
  return()
endif()

include_guard(GLOBAL)
option(FERAL_COVERAGE "Enable first-party GCC coverage" OFF)
if(FERAL_COVERAGE)
  if(CMAKE_CROSSCOMPILING OR NOT CMAKE_CXX_COMPILER_ID STREQUAL "GNU")
    message(FATAL_ERROR "Feral coverage requires native GCC")
  endif()
  file(REAL_PATH "${CMAKE_SOURCE_DIR}" _coverage_source)
  file(REAL_PATH "${CMAKE_BINARY_DIR}" _coverage_build)
  cmake_path(IS_PREFIX _coverage_build "${_coverage_source}" NORMALIZE _coverage_in_source)
  if(_coverage_in_source OR NOT PROJECT_IS_TOP_LEVEL)
    message(FATAL_ERROR "Coverage requires a separate top-level project build")
  endif()
  find_program(FERAL_GCOVR gcovr REQUIRED NO_CMAKE_FIND_ROOT_PATH)
  find_program(FERAL_GCOV gcov REQUIRED NO_CMAKE_FIND_ROOT_PATH)
  set(_coverage_report "${CMAKE_BINARY_DIR}/coverage")
  add_custom_target(coverage
    COMMAND "${CMAKE_COMMAND}" "-DFERAL_COVERAGE_RESET_BUILD=${CMAKE_BINARY_DIR}"
      -P "${CMAKE_CURRENT_LIST_FILE}"
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${_coverage_report}"
    COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${CMAKE_BINARY_DIR}"
      -C "$<CONFIG>" --output-on-failure --no-tests=error
    COMMAND "${FERAL_GCOVR}" --root "${CMAKE_SOURCE_DIR}"
      --gcov-executable "${FERAL_GCOV}" --filter "^(src|include)/"
      --html-details "${_coverage_report}/index.html"
      --xml "${_coverage_report}/cobertura.xml" "${CMAKE_BINARY_DIR}"
    WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}"
    COMMENT "Run CTest and generate fresh first-party coverage reports"
    USES_TERMINAL VERBATIM)
endif()

function(feral_coverage target)
  if(FERAL_COVERAGE)
    target_compile_options(${target} PRIVATE --coverage -O0 -g)
    get_target_property(kind ${target} TYPE)
    if(kind STREQUAL "STATIC_LIBRARY")
      target_link_options(${target} INTERFACE --coverage)
    else()
      target_link_options(${target} PRIVATE --coverage)
    endif()
    add_dependencies(coverage ${target})
  endif()
endfunction()
