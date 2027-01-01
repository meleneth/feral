module Feral
  class ModuleInspection
    Result = Struct.new(:name, :state, :details, keyword_init: true)
    FILES = {
      "android"=>Android::REQUIRED,
      "browser"=>Browser::FILES,
      "release"=>ReleasePackaging::FILES,
      "windows-amd64"=>WindowsCrossBuild::FILES,
      "vulkan"=>%w[cmake/FeralVulkan.cmake],
      "deb"=>%w[cmake/FeralDeb.cmake packaging/debian/metadata.cmake packaging/debian/README.md packaging/debian/validate.cmake],
      "quality"=>%w[cmake/FeralQuality.cmake .clang-tidy],
      "coverage"=>%w[cmake/FeralCoverage.cmake],
      "clang-format"=>%w[cmake/FeralFormat.cmake .clang-format],
      "clang-tidy"=>%w[cmake/FeralLint.cmake .clang-tidy],
      "tracy"=>%w[cmake/FeralTracy.cmake include/feral/profile.hpp],
      "docker"=>%w[Dockerfile .dockerignore],
      "gitlab"=>%w[.gitlab-ci.yml]
    }.freeze

    def initialize(project)
      @project = project
    end

    def inspect(entry, target: nil)
      return result(entry, "unsupported", "language #{@project.language}") unless entry.languages.include?(@project.language)
      raise Error, "#{entry.name} does not accept --target" if target && entry.scope != "target"
      return inspect_docker(entry) if entry.name == "docker"
      return inspect_cross_build(entry) if entry.name == "windows-amd64"
      return inspect_android(entry) if entry.name == "android"
      @document ||= CMake::AST.parse_file(File.join(@project.root, "CMakeLists.txt"))
      target ||= @project.primary_target
      if Recipes::CATALOG.key?(entry.name)
        inspect_recipe(entry, target)
      elsif entry.name == "catch2"
        inspect_catch2(entry)
      else
        inspect_module(entry, target)
      end
    end

    private

    def result(entry, state, *details)
      Result.new(name: entry.name, state: state, details: details.freeze).freeze
    end

    def file?(path)
      full = File.join(@project.root, path)
      File.file?(full) && !File.symlink?(full) && File.realpath(full) == full
    end

    def commands(name, first)
      @document.commands(name).select { |command| command.arguments.first&.raw == first }
    end

    def recorded?(key)
      return false unless file?("README.md")
      text = File.binread(File.join(@project.root, "README.md"))
      start = text.index(Documentation::START)
      finish = text.index(Documentation::FINISH)
      return false unless start && finish && start < finish
      text[start...finish].include?("<!-- feral:entry:#{key.unpack1('H*')} -->")
    end

    def linked?(target, dependency)
      commands(:target_link_libraries, target).any? do |command|
        @document.nodes.include?(command) && command.arguments.drop(1).any? { |arg| arg.raw == dependency }
      end
    end

    def inspect_android(entry)
      required = Android::REQUIRED
      present = required.select { |path| file?(path) }
      return result(entry, "available", "not installed") if present.empty? && !recorded?(entry.name)
      missing = required - present
      return result(entry, "incomplete", "missing #{missing.join(', ')}") unless missing.empty?
      return result(entry, "incomplete", "missing Android configuration") unless @project.configurations.include?("android")
      result(entry, "installed", "native Android script contract present")
    end

    def inspect_cross_build(entry)
      paths = WindowsCrossBuild::FILES
      present = paths.select { |path| file?(path) }
      return result(entry, "available", "not installed") if present.empty? && !recorded?(entry.name)
      missing = paths - present
      return result(entry, "incomplete", "missing #{missing.join(', ')}") unless missing.empty?
      return result(entry, "incomplete", "missing README entry") unless recorded?(entry.name)
      expected = [WindowsCrossBuild.dockerfile, WindowsCrossBuild.toolchain, WindowsCrossBuild.script]
      changed = paths.zip(expected).reject { |path, source| File.binread(File.join(@project.root, path)) == source }.map(&:first)
      return result(entry, "conflicting", "customized #{changed.join(', ')}") unless changed.empty?
      result(entry, "installed", "Windows AMD64 Docker cross-build files present")
    end

    def inspect_docker(entry)
      present = FILES.fetch("docker").select { |path| file?(path) }
      return result(entry, "available", "not installed") if present.empty? && !recorded?("docker")
      missing = FILES.fetch("docker") - present
      return result(entry, "incomplete", "missing #{missing.join(', ')}") unless missing.empty?
      document = DAST.parse_file(File.join(@project.root, "Dockerfile"))
      errors = DockerPolicy.audit(document, language: @project.language, root: @project.root)
      return result(entry, "conflicting", *errors) unless errors.empty?
      return result(entry, "incomplete", "missing README entry") unless recorded?("docker")
      result(entry, "installed", "dependency cache ordering checked")
    rescue ArgumentError => error
      result(entry, "conflicting", error.message)
    end

    def inspect_recipe(entry, target)
      recipe = Recipes.fetch(entry.name)
      key = "use:#{entry.name}"
      target_key = "#{key}:#{target}"
      declarations = commands(:FetchContent_Declare, "feral_#{entry.name}")
      if declarations.empty?
        return result(entry, "incomplete", "README records missing recipe") if recorded?(key) || recorded?(target_key)
        return result(entry, "available", "not installed")
      end
      return result(entry, "conflicting", "multiple or conditional declarations") unless declarations.length == 1 && @document.nodes.include?(declarations.first)
      args = declarations.first.arguments.map(&:raw)
      repo = args[args.index("GIT_REPOSITORY").to_i + 1] if args.include?("GIT_REPOSITORY")
      pin = args[args.index("GIT_TAG").to_i + 1] if args.include?("GIT_TAG")
      expected_repo = CMake::AST::Argument.literal("https://github.com/#{recipe.repo}.git").to_source
      return result(entry, "conflicting", "unexpected upstream repository") unless repo == expected_repo
      return result(entry, "incomplete", "missing revision") unless pin
      return result(entry, "outdated", "pin #{pin}; catalog #{recipe.revision}") unless pin == CMake::AST::Argument.literal(recipe.revision).to_source
      # Apply only to a private AST clone; existing recipe validation must be a no-op.
      clone = CMake::AST.parse(@document.to_source)
      begin
        recipe.apply(clone)
      rescue Error, CMake::AST::EditError => error
        return result(entry, "conflicting", error.message)
      end
      return result(entry, "incomplete", "recipe would require structural edits") unless clone.to_source == @document.to_source
      entry.requires.each do |dependency|
        check = inspect(Modules.fetch(dependency), target: nil)
        return result(entry, "incomplete", "prerequisite #{dependency}: #{check.state}") unless %w[installed prerequisite].include?(check.state)
      end
      if recipe.target && !linked?(target, recipe.target)
        return result(entry, "incomplete", "documented target link missing") if recorded?(target_key)
        return result(entry, "prerequisite", "dependency present; not linked to #{target}")
      end
      return result(entry, "incomplete", "missing README entry") unless recorded?(recipe.target ? target_key : key)
      result(entry, "installed", recipe.revision, recipe.target ? "linked to #{target}" : "build functions")
    end

    def inspect_module(entry, target)
      required = FILES.fetch(entry.name)
      key = case entry.name
            when "tracy" then "tracy:#{target}"
            when "vulkan" then "vulkan:#{target}"
            when "coverage", "clang-format", "clang-tidy" then "module:#{entry.name}"
            else entry.name
            end
      present = required.select { |path| file?(path) }
      module_file = required.find { |path| path.start_with?("cmake/") }
      includes = module_file ? commands(:include, module_file) : []
      if present.empty? && includes.empty? && !recorded?(key)
        return result(entry, "available", "not installed")
      end
      missing = required - present
      return result(entry, "incomplete", "missing #{missing.join(', ')}") unless missing.empty?
      if module_file
        return result(entry, "incomplete", "missing module include") if includes.empty?
        return result(entry, "conflicting", "ambiguous module include") unless includes.length == 1 && @document.nodes.include?(includes.first)
        CMake::AST.parse_file(File.join(@project.root, module_file))
        if SourceTools::NATIVE_MODULES.key?(entry.name)
          legacy = entry.name == "coverage" ? "tools/feral_coverage.rb" : "tools/feral_source_tool.rb"
          old = File.join(@project.root, legacy)
          source = File.binread(File.join(@project.root, module_file))
          if File.exist?(old) || File.symlink?(old) || source.include?(File.basename(legacy))
            return result(entry, "outdated", "legacy source helper; run feral use #{entry.name}")
          end
        end
      end
      if entry.name == "browser"
        return result(entry, "incomplete", "missing browser profiles") unless (%w[browser browser-release] - @project.configurations).empty?
        bindings = commands(:feral_browser, target)
        return result(entry, "incomplete", "missing browser target binding") unless bindings.one? && @document.nodes.include?(bindings.first)
      end
      if entry.name == "vulkan"
        bindings = commands(:feral_vulkan, target)
        return result(entry, recorded?(key) ? "incomplete" : "prerequisite", "missing Vulkan binding for #{target}") if bindings.empty?
        return result(entry, "conflicting", "ambiguous Vulkan binding") unless bindings.one? && @document.nodes.include?(bindings.first) && bindings.first.arguments.map(&:raw) == [target]
        ["Dockerfile", ".gitlab-ci.yml"].each do |path|
          next unless file?(path)
          source = File.binread(File.join(@project.root, path))
          return result(entry, "incomplete", "missing Vulkan packages in #{path}") unless Engineering::VULKAN_PACKAGES.all? { |name| source.match?(/(?:^|\s)#{Regexp.escape(name)}(?:\s|$)/) }
        end
      end
      if entry.name == "tracy"
        release = DependencyVersions.fetch("tracy")
        source = File.binread(File.join(@project.root, "cmake/FeralTracy.cmake"))
        pin = source[/GIT_TAG\s+(v[0-9.]+)/, 1]
        return result(entry, "outdated", "pin #{pin || '(missing)'}; catalog #{release.tag}") unless pin == release.tag
        bindings = commands(:feral_tracy, target)
        return result(entry, recorded?(key) ? "incomplete" : "prerequisite", "missing binding for #{target}") if bindings.empty?
        return result(entry, "conflicting", "ambiguous Tracy binding") unless bindings.length == 1 && @document.nodes.include?(bindings.first)
      end
      if %w[quality coverage].include?(entry.name)
        function = entry.name == "quality" ? "feral_quality" : "feral_coverage"
        owned = @document.nodes.grep(CMake::AST::Command).select do |node|
          %w[add_executable add_library].include?(node.name.downcase) &&
            node.arguments.drop(1).any? { |arg| arg.raw.start_with?("src/", "tests/") }
        end
        owned.each do |node|
          name = node.arguments.first.raw
          bindings = commands(function, name)
          return result(entry, "incomplete", "missing #{function} for #{name}") if bindings.empty?
          return result(entry, "conflicting", "ambiguous #{function} for #{name}") unless bindings.length == 1 && @document.nodes.include?(bindings.first)
        end
      end
      entry.requires.each do |dependency|
        check = inspect(Modules.fetch(dependency))
        return result(entry, "incomplete", "prerequisite #{dependency}: #{check.state}") unless check.state == "installed"
      end
      return result(entry, "incomplete", "missing README entry") unless recorded?(key)
      result(entry, "installed", "required files and structural bindings present")
    rescue CMake::AST::ParseError => error
      result(entry, "conflicting", error.message)
    end

    def inspect_catch2(entry)
      declarations = commands(:FetchContent_Declare, "catch2")
      return result(entry, recorded?("catch2") ? "incomplete" : "available", "missing declaration") if declarations.empty?
      return result(entry, "conflicting", "ambiguous Catch2 declaration") unless declarations.length == 1 && @document.nodes.include?(declarations.first)
      args = declarations.first.arguments.map(&:raw)
      return result(entry, "conflicting", "unexpected Catch2 repository") unless args.include?('"https://github.com/catchorg/Catch2.git"')
      expected = DependencyVersions.fetch("catch2").tag
      actual = args[args.index("GIT_TAG").to_i + 1] if args.include?("GIT_TAG")
      return result(entry, "outdated", "pin #{actual || '(missing)'}; catalog #{expected}") unless actual == CMake::AST::Argument.literal(expected).to_source
      return result(entry, "incomplete", "missing test integration") unless file?("tests/smoke.cpp") &&
        linked?("#{@project.name}_smoke", "Catch2::Catch2WithMain") && commands(:FetchContent_MakeAvailable, "catch2").length == 1
      return result(entry, "incomplete", "missing README entry") unless recorded?("catch2")
      result(entry, "installed", expected)
    end
  end
end
