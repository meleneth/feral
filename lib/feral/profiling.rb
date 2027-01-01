require_relative "dependency_versions"

module Feral
  module Profiling
    def tracy(target: nil)
      target ||= @project.name
      validate_name(target)
      release = DependencyVersions.fetch("tracy")
      detail = "Tracy #{release.tag} for `#{target}`; include `feral/profile.hpp`, activate `desktop-tracy`, then run and attach the profiler."
      previous = detail.sub(release.tag, release.previous_tag)
      edit("tracy:#{target}", "Enable Tracy for #{target}", detail, previous_description: previous) do |document|
        document.target(target).declaration
        relative = "cmake/FeralTracy.cmake"
        path = File.join(@project.root, relative)
        if File.file?(path)
          original = File.binread(path)
          if original == tracy_module(release.previous_tag)
            atomic_write(path, tracy_module)
          elsif original != tracy_module && original.include?(release.previous_tag)
            raise Error, "Customized #{relative} pins #{release.previous_tag}; expected #{release.tag}, upgrade manually"
          end
        else
          scaffold(relative, tracy_module)
        end
        scaffold("include/feral/profile.hpp", profile_header)
        project = document.nodes.grep(CMake::AST::Command).find { |node| node.name.casecmp?("project") }
        raise Error, "missing top-level project" unless project
        includes = document.commands(:include).select { |node| node.arguments.first&.raw == "cmake/FeralTracy.cmake" }
        if includes.empty?
          document.insert_after(project, "include(cmake/FeralTracy.cmake)")
        elsif includes.length != 1 || !document.nodes.include?(includes.first)
          raise Error, "ambiguous Tracy module include"
        end
        ensure_statement(document, "feral_tracy(#{target})", key: ["feral_tracy", target])
      end
    end

    private

    def tracy_module(tag = DependencyVersions.fetch("tracy").tag)
      version = tag.delete_prefix("v")
      <<~CMAKE
        include_guard(GLOBAL)
        option(FERAL_TRACY "Enable Tracy profiling" OFF)
        add_library(feral_tracy_client INTERFACE)
        target_include_directories(feral_tracy_client INTERFACE "${CMAKE_CURRENT_LIST_DIR}/../include")
        if(FERAL_TRACY)
          if(EMSCRIPTEN)
            message(FATAL_ERROR "Tracy profiling is not supported for browser builds")
          endif()
          set(FERAL_DEPENDENCIES AUTO CACHE STRING "Dependency acquisition")
          if(NOT FERAL_DEPENDENCIES MATCHES "^(AUTO|SYSTEM|SOURCE)$")
            message(FATAL_ERROR "Expected AUTO, SYSTEM or SOURCE")
          endif()
          if(NOT FERAL_DEPENDENCIES STREQUAL "SOURCE")
            find_package(TracyLocal #{version} EXACT CONFIG QUIET)
          endif()
          if(NOT FERAL_DEPENDENCIES STREQUAL "SOURCE" AND TracyLocal_FOUND AND TARGET TracyLocal::Client)
            target_link_libraries(feral_tracy_client INTERFACE TracyLocal::Client)
            message(STATUS "TracyLocal ${TracyLocal_VERSION} SYSTEM ${TracyLocal_DIR}")
          elseif(FERAL_DEPENDENCIES STREQUAL "SYSTEM")
            message(FATAL_ERROR "Tracy profiling requires the localhost-only TracyLocal #{version} client")
          else()
            include(FetchContent)
            set(TRACY_ENABLE ON CACHE BOOL "" FORCE)
            set(TRACY_ON_DEMAND ON CACHE BOOL "" FORCE)
            set(TRACY_NO_SYSTEM_TRACING ON CACHE BOOL "" FORCE)
            set(TRACY_ONLY_LOCALHOST ON CACHE BOOL "" FORCE)
            set(TRACY_NO_BROADCAST ON CACHE BOOL "" FORCE)
            FetchContent_Declare(feral_tracy_src
              GIT_REPOSITORY https://github.com/wolfpld/tracy.git
              GIT_TAG #{tag} GIT_SHALLOW TRUE)
            FetchContent_MakeAvailable(feral_tracy_src)
            target_link_libraries(feral_tracy_client INTERFACE Tracy::TracyClient)
            message(STATUS "TracyLocal SOURCE wolfpld/tracy@#{tag}")
          endif()
          target_compile_definitions(feral_tracy_client INTERFACE FERAL_TRACY_ENABLED=1)
        endif()
        function(feral_tracy target)
          target_link_libraries(${target} PRIVATE feral_tracy_client)
        endfunction()
      CMAKE
    end

    def profile_header
      <<~'CPP'
        #pragma once
        #if defined(FERAL_TRACY_ENABLED)
        #include <tracy/Tracy.hpp>
        #define FERAL_ZONE() ZoneScoped
        #define FERAL_ZONE_NAMED(name) ZoneScopedN(name)
        #define FERAL_FRAME() FrameMark
        #define FERAL_PLOT(name, value) TracyPlot(name, value)
        #else
        #define FERAL_ZONE() ((void)0)
        #define FERAL_ZONE_NAMED(name) ((void)0)
        #define FERAL_FRAME() ((void)0)
        #define FERAL_PLOT(name, value) ((void)0)
        #endif
      CPP
    end
  end
end
