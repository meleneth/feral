# frozen_string_literal: true

module Feral
  module Browser
    MODULE = "cmake/FeralBrowser.cmake"
    DRIVER = "tools/build-browser.sh"
    SERVER = "tools/serve-browser.sh"
    FILES = [MODULE, DRIVER, SERVER].freeze

    def browser
      target = @project.primary_target
      raise Error, "invalid browser target" unless /\A[A-Za-z][A-Za-z0-9_-]*\z/.match?(target)
      edit("browser", "Install standalone WebAssembly builds",
           "Run `feral build --configuration browser-release` or `bash #{DRIVER} Release`. Serve with `bash #{SERVER} Release`. The browser output is isolated in the build directory.") do |document|
        raise Error, "browser requires an executable" unless document.target(target).declaration.name.casecmp?("add_executable")
        Browser.files.each do |path, content|
          full = File.join(@project.root, path)
          parent = File.dirname(full)
          until parent == @project.root
            raise Error, "unsafe browser directory: #{parent}" if File.symlink?(parent) ||
              (File.exist?(parent) && !File.directory?(parent))
            parent = File.dirname(parent)
          end
          if File.exist?(full) || File.symlink?(full)
            raise Error, "conflicting browser file: #{path}" unless File.file?(full) &&
              File.realpath(full) == full && File.binread(full) == content
          end
          scaffold(path, content)
        end
        ensure_statement(document, "include(#{MODULE})", key: ["include", MODULE])
        ensure_statement(document, "feral_browser(#{target})", key: ["feral_browser"])
        data = JSON.parse(File.binread(@project.path))
        missing = %w[browser browser-release] - data.fetch("configurations")
        unless missing.empty?
          data.fetch("configurations").concat(missing)
          atomic_write(@project.path, JSON.pretty_generate(data) + "\n")
        end
      end
    end

    def self.files
      {
        MODULE => <<~'CMAKE',
          include_guard(GLOBAL)
          function(feral_browser target)
            if(NOT EMSCRIPTEN)
              return()
            endif()
            set_target_properties(${target} PROPERTIES
              OUTPUT_NAME index SUFFIX ".html"
              RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/web")
            # WebGL 2 is opt-in: project code must supply a compatible renderer.
            option(FERAL_BROWSER_WEBGL2 "Require WebGL 2" OFF)
            if(FERAL_BROWSER_WEBGL2)
              target_link_options(${target} PRIVATE "-sMIN_WEBGL_VERSION=2" "-sMAX_WEBGL_VERSION=2")
            endif()
            set(FERAL_BROWSER_ASSETS "" CACHE PATH "Optional asset directory mounted at /assets")
            if(NOT FERAL_BROWSER_ASSETS STREQUAL "")
              if(NOT IS_DIRECTORY "${FERAL_BROWSER_ASSETS}")
                message(FATAL_ERROR "Invalid browser asset directory")
              endif()
              file(GLOB_RECURSE assets CONFIGURE_DEPENDS LIST_DIRECTORIES false "${FERAL_BROWSER_ASSETS}/*")
              set_property(TARGET ${target} APPEND PROPERTY LINK_DEPENDS "${assets}")
              target_link_options(${target} PRIVATE "SHELL:--preload-file \"${FERAL_BROWSER_ASSETS}@/assets\"")
            endif()
          endfunction()
        CMAKE
        DRIVER => <<~'BASH',
          #!/usr/bin/env bash
          set -euo pipefail
          root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
          config="${1:-Release}"
          if (( $# > 0 )); then shift; fi
          case "$config" in
            Debug) profile=browser ;;
            Release) profile=browser-release ;;
            *) echo "Expected Debug or Release" >&2; exit 2 ;;
          esac
          command -v emcmake >/dev/null || { echo "Activate the Emscripten SDK first." >&2; exit 1; }
          build="$root/build/browser/$profile"
          emcmake cmake -S "$root" -B "$build" -DCMAKE_BUILD_TYPE="$config" \
            -DFERAL_DEPENDENCIES=SOURCE -DFERAL_SANITIZER=none -DFERAL_COVERAGE=OFF \
            -DFERAL_CLANG_TIDY=OFF -DFERAL_TRACY=OFF "$@"
          cmake --build "$build" --config "$config"
          test -s "$build/web/index.html"
          test -s "$build/web/index.wasm"
          test -s "$build/web/index.js"
        BASH
        SERVER => <<~'BASH'
          #!/usr/bin/env bash
          set -euo pipefail
          root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
          case "${1:-Release}" in
            Debug) profile=browser ;;
            Release) profile=browser-release ;;
            *) echo "Expected Debug or Release" >&2; exit 2 ;;
          esac
          [[ $# -le 1 ]] || exit 2
          web="$root/build/browser/$profile/web"
          test -s "$web/index.html" || { echo "Build the browser target first." >&2; exit 1; }
          exec python3 -m http.server "${FERAL_BROWSER_PORT:-12333}" --bind 127.0.0.1 --directory "$web"
        BASH
      }
    end
  end
end
