include_guard(GLOBAL)

# Formatting is an optional build target, not a normal-build prerequisite.
find_program(FERAL_CLANG_FORMAT clang-format NO_CMAKE_FIND_ROOT_PATH)
if(NOT FERAL_CLANG_FORMAT)
  set(FERAL_CLANG_FORMAT clang-format)
endif()

function(feral_format_target target)
  set(_sources)
  foreach(_directory IN ITEMS src include tests)
    set(_root "${CMAKE_CURRENT_SOURCE_DIR}/${_directory}")
    if(IS_SYMLINK "${_root}")
      continue()
    endif()
    foreach(_extension IN ITEMS c cc cpp cxx h hh hpp hxx)
      file(GLOB_RECURSE _matches LIST_DIRECTORIES false CONFIGURE_DEPENDS "${_root}/*.${_extension}")
      foreach(_source IN LISTS _matches)
        if(NOT IS_SYMLINK "${_source}")
          list(APPEND _sources "${_source}")
        endif()
      endforeach()
    endforeach()
  endforeach()
  list(REMOVE_DUPLICATES _sources)
  list(SORT _sources)
  list(LENGTH _sources _length)
  if(NOT _length)
    add_custom_target(${target}
      COMMAND "${CMAKE_COMMAND}" -E echo "No first-party source files"
      COMMAND "${CMAKE_COMMAND}" -E false VERBATIM)
    return()
  endif()
  # Construct native commands in bounded batches, with no shell expansion.
  set(_commands)
  set(_offset 0)
  while(_offset LESS _length)
    list(SUBLIST _sources ${_offset} 64 _batch)
    list(APPEND _commands COMMAND "${FERAL_CLANG_FORMAT}" ${ARGN} ${_batch})
    math(EXPR _offset "${_offset} + 64")
  endwhile()
  add_custom_target(${target} ${_commands}
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
    USES_TERMINAL VERBATIM)
endfunction()

feral_format_target(format -i)
feral_format_target(format-check --dry-run --Werror)
