# frozen_string_literal: true

module Feral
  # Catalog entries are maintained with the generator, never read from project input.
  Dependency = Struct.new(:package, :minimum, :target, :repo, :pin, :debian,
                          :headers, :options, :installed_target, :commands, :provider_variable, :requires_provider, keyword_init: true) do
    def emit(document, name)
      fallback = options.to_h.map { |key, value| "set(#{key} #{value} CACHE BOOL \"Source option\")" }
      subdir = headers ? " SOURCE_SUBDIR feral_header_only" : ""
      fallback << "FetchContent_Declare(#{name} GIT_REPOSITORY https://github.com/#{repo}.git GIT_TAG #{pin}#{subdir})"
      fallback << "FetchContent_MakeAvailable(#{name})"
      if headers
        fallback << "add_library(#{target} INTERFACE IMPORTED)"
        fallback << "set_property(TARGET #{target} PROPERTY INTERFACE_INCLUDE_DIRECTORIES \"${#{name}_SOURCE_DIR}/#{headers}\")"
      end
      branches(fallback).each { |block| document.append_block(block) }
    end

    def branches(fallback)
      installed = installed_target || target
      check = commands ? commands.map { |cmd| "COMMAND #{cmd}" }.join(" AND ") : "TARGET #{installed}"
      enabled = 'NOT FERAL_DEPENDENCIES STREQUAL "SOURCE"'
      enabled += " AND #{requires_provider} STREQUAL \"SYSTEM\"" if requires_provider
      discovery = <<~CMAKE
        if(#{enabled})
          find_package(#{package} #{minimum} CONFIG QUIET)
        endif()
      CMAKE
      resolution = <<~CMAKE
        if(#{enabled} AND #{package}_FOUND AND #{check})
          #{installed == target ? "" : "add_library(#{target} ALIAS #{installed})"}
          #{provider_variable ? "set(#{provider_variable} SYSTEM)\n  " : ""}message(STATUS "#{package} SYSTEM ${#{package}_VERSION} ${#{package}_DIR}")
        elseif(FERAL_DEPENDENCIES STREQUAL "SYSTEM")
          message(FATAL_ERROR "Missing or incompatible #{package} #{minimum} (#{check})")
        else()
          #{fallback.join("\n  ")}
          #{provider_variable ? "set(#{provider_variable} SOURCE)\n  " : ""}message(STATUS "#{package} SOURCE #{repo}@#{pin}")
        endif()
      CMAKE
      [discovery.chomp, resolution.chomp]
    end
  end
end
