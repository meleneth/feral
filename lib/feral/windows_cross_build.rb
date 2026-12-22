# frozen_string_literal: true

module Feral
  module WindowsCrossBuild
    DOCKERFILE = "docker/windows-amd64/Dockerfile"
    TOOLCHAIN = "cmake/toolchains/windows-amd64.cmake"
    SCRIPT = "tools/cross-build-windows-amd64.sh"
    FILES = [DOCKERFILE, TOOLCHAIN, SCRIPT].freeze
    PACKAGES = %w[
      ca-certificates git cmake ninja-build g++ g++-mingw-w64-x86-64-posix
      binutils-mingw-w64-x86-64 pkg-config python3 llvm glslang-tools file
    ].freeze

    def windows_amd64
      edit("windows-amd64", "Add Windows AMD64 cross-build",
           "Run `feral cross-build` or `bash #{SCRIPT}` on Linux with Docker. Release artifacts are in `build/windows/amd64-release/`. Windows executables are not run on Linux.") do |_document|
        {
          DOCKERFILE => WindowsCrossBuild.dockerfile,
          TOOLCHAIN => WindowsCrossBuild.toolchain,
          SCRIPT => WindowsCrossBuild.script
        }.each do |path, source|
          full = File.join(@project.root, path)
          parent = File.dirname(full)
          until parent == @project.root
            raise Error, "unsafe cross-build directory: #{parent}" if File.symlink?(parent) ||
              (File.exist?(parent) && !File.directory?(parent))
            parent = File.dirname(parent)
          end
          if File.exist?(full) || File.symlink?(full)
            raise Error, "conflicting cross-build file: #{path}" unless File.file?(full) &&
              File.realpath(full) == full && File.binread(full) == source
          end
          scaffold(path, source)
        end
      end
    end

    def self.dockerfile
      packages = PACKAGES
      DAST.build do
        from "ruby:4.0.10-trixie" do
          append_run "apt-get update && apt-get install -y --no-install-recommends #{packages.join(' ')} && rm -rf /var/lib/apt/lists/*"
          workdir "/workspace"
        end
      end.to_source
    end

    def self.toolchain
      <<~'CMAKE'
        set(CMAKE_SYSTEM_NAME Windows)
        set(CMAKE_SYSTEM_PROCESSOR AMD64)
        set(CMAKE_C_COMPILER x86_64-w64-mingw32-gcc-posix)
        set(CMAKE_CXX_COMPILER x86_64-w64-mingw32-g++-posix)
        set(CMAKE_RC_COMPILER x86_64-w64-mingw32-windres)
        set(CMAKE_FIND_ROOT_PATH /usr/x86_64-w64-mingw32)

        # Build-time tools (Ruby, Python, shader compilers) are Linux programs.
        # Target headers, libraries and packages must come from the Windows root.
        set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
        set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
        set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
        set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
        set(ENV{PKG_CONFIG_PATH} "")
        set(ENV{PKG_CONFIG_LIBDIR} "/usr/x86_64-w64-mingw32/lib/pkgconfig:/usr/x86_64-w64-mingw32/share/pkgconfig")

        # Prefer static MinGW runtime libraries, including POSIX winpthread.
        # Windows system DLL imports still link through their import libraries.
        set(CMAKE_EXE_LINKER_FLAGS_INIT "-static")
      CMAKE
    end

    def self.script
      <<~'BASH'
        #!/usr/bin/env bash
        set -euo pipefail

        [[ $# -eq 0 ]] || { echo "usage: bash tools/cross-build-windows-amd64.sh" >&2; exit 2; }
        [[ "$(uname -s)" == Linux ]] || { echo "Cross-build requires a Linux host." >&2; exit 1; }
        command -v docker >/dev/null || { echo "Docker is required." >&2; exit 1; }
        root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
        # Docker's --mount argument uses CSV syntax.
        [[ "$root" != *','* && "$root" != *'"'* ]] || {
          echo "Project path cannot contain commas or double quotes." >&2; exit 1;
        }

        scratch="$(mktemp -d)"
        trap 'rm -rf -- "$scratch"' EXIT
        # Cache the compiler image independently of application source.
        docker build --platform linux/amd64 --iidfile "$scratch/image" \
          "$root/docker/windows-amd64"
        image="$(cat "$scratch/image")"
        docker run --rm --platform linux/amd64 --user "$(id -u):$(id -g)" \
          --env HOME=/tmp --workdir /workspace \
          --mount "type=bind,source=$root,target=/workspace" "$image" \
          bash -euo pipefail -c '
            cmake -S /workspace -B /workspace/build/windows/amd64-release -G Ninja \
              -DCMAKE_BUILD_TYPE=Release \
              -DCMAKE_TOOLCHAIN_FILE=/workspace/cmake/toolchains/windows-amd64.cmake \
              -DFERAL_DEPENDENCIES=SOURCE \
              -DFERAL_SANITIZER=none -DFERAL_COVERAGE=OFF \
              -DFERAL_CLANG_TIDY=OFF -DFERAL_TRACY=OFF
            cmake --build /workspace/build/windows/amd64-release --config Release
          '
        printf 'Windows AMD64 build: %s/build/windows/amd64-release/\n' "$root"
      BASH
    end
  end
end
