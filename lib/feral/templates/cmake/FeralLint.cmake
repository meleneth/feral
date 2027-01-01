include_guard(GLOBAL)

# LLVM's own compilation-database runner, not a generated CLI.
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
find_program(FERAL_RUN_CLANG_TIDY NAMES run-clang-tidy run-clang-tidy-19 NO_CMAKE_FIND_ROOT_PATH)
if(NOT FERAL_RUN_CLANG_TIDY)
  set(FERAL_RUN_CLANG_TIDY run-clang-tidy)
endif()

# run-clang-tidy matches absolute paths. Escape the project root once before
# anchoring its filter; do not accidentally lint dependency src directories.
file(REAL_PATH "${CMAKE_CURRENT_SOURCE_DIR}" _feral_lint_root)
foreach(_char IN ITEMS "\\" "." "^" "$" "*" "+" "?" "(" ")" "[" "]" "{" "}" "|")
  string(REPLACE "${_char}" "\\${_char}" _feral_lint_root "${_feral_lint_root}")
endforeach()
set(_feral_lint_filter "^${_feral_lint_root}/(src|include|tests)/")
add_custom_target(lint
  COMMAND "${FERAL_RUN_CLANG_TIDY}" -p "${CMAKE_BINARY_DIR}"
    -source-filter "${_feral_lint_filter}"
    -header-filter "${_feral_lint_filter}" "-warnings-as-errors=*"
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
  COMMENT "Analyze first-party translation units in the compilation database"
  USES_TERMINAL VERBATIM)
