module Feral
  module Engineering
    # Vulkan is a native SDK capability, not a FetchContent dependency.
    # Keep the build manifest and generated Debian environments in lockstep.
    VULKAN_PACKAGES = %w[libvulkan-dev glslang-tools mesa-vulkan-drivers].freeze
    CPP_PACKAGES = %w[
      ca-certificates git cmake ninja-build g++ clang-tidy clang-format gcovr python3 llvm pkg-config
      libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxi-dev
      libwayland-dev libxkbcommon-dev libgl1-mesa-dev libegl1-mesa-dev libasound2-dev
    ].freeze

    def vulkan(target: nil)
      consumer = target || @project.primary_target
      validate_name(consumer)
      edit("vulkan:#{consumer}", "Install Vulkan SDK for #{consumer}",
           "Vulkan 1.2 SDK and offline GLSL compilation for `#{consumer}`; Debian build policy includes the loader, shader compiler and software driver.") do |document|
        document.target(consumer).declaration
        scaffold("cmake/FeralVulkan.cmake", vulkan_module)
        module_path = File.join(@project.root, "cmake/FeralVulkan.cmake")
        raise Error, "conflicting Vulkan module" unless File.binread(module_path) == vulkan_module
        project = document.nodes.grep(CMake::AST::Command).find { |node| node.name.casecmp?("project") }
        raise Error, "missing top-level project" unless project
        includes = document.commands(:include).select { |node| node.arguments.first&.raw == "cmake/FeralVulkan.cmake" }
        if includes.empty?
          document.insert_after(project, "include(cmake/FeralVulkan.cmake)")
        elsif includes.length != 1 || !document.nodes.include?(includes.first) ||
              includes.first.arguments.map(&:raw) != ["cmake/FeralVulkan.cmake"]
          raise Error, "ambiguous Vulkan module include"
        end
        ensure_statement(document, "feral_vulkan(#{consumer})", key: ["feral_vulkan", consumer])
        upgrade_vulkan_environment
      end
    end

    def quality
      edit("quality", "Install strict quality policy", "Strict compiler warnings, clang-tidy and isolated sanitizer profiles (`desktop-asan`, `desktop-ubsan`, `desktop-tsan`, `desktop-lint`).") do |document|
        scaffold("cmake/FeralQuality.cmake", quality_module)
        scaffold(".clang-tidy", clang_tidy_config)
        project = document.nodes.grep(CMake::AST::Command).find { |node| node.name.casecmp?("project") }
        raise Error, "missing top-level project" unless project
        includes = document.commands(:include).select { |node| node.arguments.first&.raw == "cmake/FeralQuality.cmake" }
        if includes.empty?
          document.insert_after(project, "include(cmake/FeralQuality.cmake)")
        elsif includes.length != 1 || !document.nodes.include?(includes.first)
          raise Error, "ambiguous quality module include"
        end
        owned = document.nodes.grep(CMake::AST::Command).select do |node|
          %w[add_executable add_library].include?(node.name.downcase) &&
            node.arguments.drop(1).any? { |arg| arg.raw.start_with?("src/", "tests/") }
        end
        owned.each { |node| apply_quality(document, node.arguments.first.raw) }
      end
    end

    def docker_document
      path = File.join(@project.root, "Dockerfile")
      raise Error, "not a regular Dockerfile" unless File.file?(path) && !File.symlink?(path)
      DAST.parse_file(path)
    end

    def docker
      edit("docker", "Add Debian build container", "Build and test in Docker with `docker build -t project .`.") do |_document|
        path = File.join(@project.root, "Dockerfile")
        if File.exist?(path) || File.symlink?(path)
          document = docker_document
          errors = DockerPolicy.audit(document, language: @project.language, root: @project.root)
          raise Error, errors.join("; ") unless errors.empty?
        else
          document = @project.language == "cpp" ? build_docker_document : DockerPolicy.generate(@project)
          scaffold("Dockerfile", document.to_source)
        end
        ignore = @project.language == "cpp" ? ".git\nbuild\n.feral\n" : DockerPolicy.ignore(@project.language)
        scaffold(".dockerignore", ignore)
      end
    end

    def docker_base_image(selector, image)
      edit("docker-base:#{selector}", "Change Docker base image", "Docker build stage `#{selector}` uses `#{image}`.") do |_document|
        original = docker_document
        updated = original.edit { stage(selector).base_image(image) }
        atomic_write(File.join(@project.root, "Dockerfile"), updated.to_source) unless original.to_source == updated.to_source
      end
    end

    def docker_user(selector, identity)
      edit("docker-user:#{selector}", "Change Docker build user", "Docker build stage `#{selector}` uses explicit USER `#{identity}`.") do |_document|
        original = docker_document
        original.stage(selector).user # preserve strict existing-instruction CLI contract
        updated = original.edit { stage(selector).user(identity) }
        atomic_write(File.join(@project.root, "Dockerfile"), updated.to_source) unless original.to_source == updated.to_source
      end
    end

    def ci
      quality
      edit("gitlab", "Add GitLab CI", "GitLab CI runs debug, release, sanitizer and clang-tidy jobs. No GitHub Actions.") do |_document|
        scaffold(".gitlab-ci.yml", gitlab_source)
      end
    end

    private

    def apply_quality(document, target)
      ensure_statement(document, "feral_quality(#{target})", key: ["feral_quality", target])
    end

    def quality_module
      <<~'CMAKE'
        include_guard(GLOBAL)
        set(FERAL_SANITIZER none CACHE STRING "First-party sanitizer")
        set_property(CACHE FERAL_SANITIZER PROPERTY STRINGS none address undefined thread)
        option(FERAL_CLANG_TIDY "Run clang-tidy on first-party targets" OFF)
        if(NOT FERAL_SANITIZER MATCHES "^(none|address|undefined|thread)$")
          message(FATAL_ERROR "Unsupported FERAL_SANITIZER")
        endif()
        if(FERAL_CLANG_TIDY)
          find_program(FERAL_CLANG_TIDY_EXE NAMES clang-tidy REQUIRED NO_CMAKE_FIND_ROOT_PATH)
        endif()
        function(feral_quality target)
          if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
            target_compile_options(${target} PRIVATE -Wall -Wextra -Wpedantic -Wconversion -Wsign-conversion -Wshadow -Wdouble-promotion -Werror)
            if(NOT FERAL_SANITIZER STREQUAL "none")
              target_compile_options(${target} PRIVATE "-fsanitize=${FERAL_SANITIZER}" -fno-omit-frame-pointer -fno-sanitize-recover=all)
              get_target_property(kind ${target} TYPE)
              if(kind STREQUAL "STATIC_LIBRARY")
                target_link_options(${target} INTERFACE "-fsanitize=${FERAL_SANITIZER}")
              else()
                target_link_options(${target} PRIVATE "-fsanitize=${FERAL_SANITIZER}")
              endif()
            endif()
          elseif(MSVC)
            target_compile_options(${target} PRIVATE /W4 /WX)
            if(NOT FERAL_SANITIZER STREQUAL "none")
              message(FATAL_ERROR "Feral sanitizer profiles require GNU or Clang")
            endif()
          elseif(NOT FERAL_SANITIZER STREQUAL "none")
            message(FATAL_ERROR "Unsupported sanitizer compiler")
          endif()
          if(FERAL_CLANG_TIDY)
            set_property(TARGET ${target} PROPERTY CXX_CLANG_TIDY "${FERAL_CLANG_TIDY_EXE};--warnings-as-errors=*")
          endif()
        endfunction()
      CMAKE
    end

    def clang_tidy_config
      <<~YAML
        Checks: '-*,bugprone-*,performance-*,portability-*,modernize-use-nullptr,modernize-use-override'
        WarningsAsErrors: '*'
        HeaderFilterRegex: '(^|/)(src|include|tests)/'
        SystemHeaders: false
      YAML
    end

    def vulkan_enabled?
      CMake::AST.parse_file(@path).commands(:include).any? { |node| node.arguments.first&.raw == "cmake/FeralVulkan.cmake" }
    end

    def native_packages(vulkan)
      CPP_PACKAGES + (vulkan ? VULKAN_PACKAGES : [])
    end

    def vulkan_module
      <<~'CMAKE'
        include_guard(GLOBAL)
        find_package(Vulkan 1.2 REQUIRED COMPONENTS glslangValidator)

        function(feral_vulkan target)
          get_target_property(kind ${target} TYPE)
          if(kind STREQUAL "STATIC_LIBRARY" OR kind STREQUAL "SHARED_LIBRARY")
            target_link_libraries(${target} PUBLIC Vulkan::Vulkan)
          else()
            target_link_libraries(${target} PRIVATE Vulkan::Vulkan)
          endif()
        endfunction()

        # Explicit input, output and include dependencies. No shader compiler
        # is invoked at runtime. Relative outputs live in the build tree.
        function(feral_compile_shader target source output)
          get_filename_component(input "${source}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_SOURCE_DIR}")
          get_filename_component(binary "${output}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_BINARY_DIR}")
          get_filename_component(directory "${binary}" DIRECTORY)
          add_custom_command(
            OUTPUT "${binary}"
            COMMAND "${CMAKE_COMMAND}" -E make_directory "${directory}"
            COMMAND Vulkan::glslangValidator -V --target-env vulkan1.2 -o "${binary}" "${input}"
            DEPENDS "${input}" Vulkan::glslangValidator ${ARGN}
            VERBATIM)
          string(SHA256 shader_id "${binary}")
          add_custom_target(feral_shader_${shader_id} DEPENDS "${binary}")
          add_dependencies(${target} feral_shader_${shader_id})
        endfunction()
      CMAKE
    end

    def upgrade_vulkan_environment
      path = File.join(@project.root, "Dockerfile")
      if File.exist?(path) || File.symlink?(path)
        document = docker_document
        before = build_docker_document(vulkan: false).instructions_of(DAST::Run).first.to_source
        after = build_docker_document(vulkan: true).instructions_of(DAST::Run).first.to_source
        matches = document.instructions_of(DAST::Run).select { |node| [before, after].include?(node.to_source) }
        raise Error, "cannot safely migrate customized Docker SDK package layer" unless matches.one?
        node = matches.first
        if node.to_source == before
          updated = document.replace(node.byte_range, after)
          atomic_write(path, updated.to_source)
        end
      end
      path = File.join(@project.root, ".gitlab-ci.yml")
      if File.exist?(path) || File.symlink?(path)
        raise Error, "not a regular GitLab CI file" unless File.file?(path) && !File.symlink?(path)
        before = gitlab_source(vulkan: false).lines.find { |line| line.include?("apt-get install") }
        after = gitlab_source(vulkan: true).lines.find { |line| line.include?("apt-get install") }
        lines = File.binread(path).lines
        indexes = lines.each_index.select { |index| [before, after].include?(lines[index]) }
        raise Error, "cannot safely migrate customized GitLab SDK package layer" unless indexes.one?
        index = indexes.first
        if lines[index] == before
          lines[index] = after
          atomic_write(path, lines.join)
        end
      end
    end

    def build_docker_document(vulkan: vulkan_enabled?)
      packages = native_packages(vulkan)
      DAST.build do
        from "ruby:4.0.10-trixie" do
          apt_install packages
          workdir "/workspace"
          append_copy ".", "."
          append_run "export CMAKE_BUILD_PARALLEL_LEVEL=#{BUILD_JOBS_SHELL} && cmake -S . -B build/container -G Ninja -DCMAKE_BUILD_TYPE=Debug " \
            "&& cmake --build build/container " \
            "&& ctest --test-dir build/container --output-on-failure --no-tests=error"
          cmd %w[ctest --test-dir build/container --output-on-failure --no-tests=error]
        end
      end
    end

    def gitlab_source(vulkan: vulkan_enabled?)
      <<~YAML
        image: ruby:4.0.10-trixie
        stages: [test]
        desktop:
          stage: test
          parallel:
            matrix:
              - BUILD_TYPE: [Debug, Release]
                SANITIZER: [none]
                TIDY: ['OFF']
              - BUILD_TYPE: [Debug]
                SANITIZER: [address, undefined]
                TIDY: ['OFF']
              - BUILD_TYPE: [Debug]
                SANITIZER: [none]
                TIDY: ['ON']
          before_script:
            - apt-get update
            - apt-get install -y --no-install-recommends #{native_packages(vulkan).join(" ")}
          script:
            - export CMAKE_BUILD_PARALLEL_LEVEL=#{BUILD_JOBS_SHELL}
            - cmake -S . -B build/ci -G Ninja -DCMAKE_BUILD_TYPE="$BUILD_TYPE" -DFERAL_SANITIZER="$SANITIZER" -DFERAL_CLANG_TIDY="$TIDY"
            - cmake --build build/ci
            - ctest --test-dir build/ci --output-on-failure --no-tests=error
      YAML
    end
  end
end
