require "digest"

module Feral
  module SourceTools
    NATIVE_MODULES = {
      "coverage" => "FeralCoverage",
      "clang-format" => "FeralFormat",
      "clang-tidy" => "FeralLint"
    }.freeze

    # Recognize only byte-identical historical generator output. Never replace
    # custom CMake or delete an authored helper during a module upgrade.
    LEGACY_DIGESTS = {
      "cmake/FeralCoverage.cmake" => "30a689778f827dfc2a116b031c2512d068b12025f09c49a11eb4c20d89a4f3e8",
      "cmake/FeralFormat.cmake" => "691d8336e320a2a0a76373ae9ae9ead04a0aaf737e2ea17ca9c92cf48a8caf74",
      "cmake/FeralLint.cmake" => "31e1cae3c519754d02eb7d4e636f272cd2ca9b145850f539760a5db9f4732401",
      "tools/feral_coverage.rb" => "49083063273ca19f268ea93c53d20b75f02b3bf893dfdfd9222ccb312e9f3998",
      "tools/feral_source_tool.rb" => "c9af2838297e61ffaf192b445aef3401ec488e23b7232b865be223d14efa717a"
    }.freeze

    LEGACY_DESCRIPTIONS = {
      "coverage" => "Run `feral coverage` for native GCC/gcovr HTML and Cobertura reports in the desktop-coverage build.",
      "clang-format" => "Run `feral format` to rewrite first-party sources or `feral format-check` to verify them.",
      "clang-tidy" => "Run `feral lint` for compilation-database-based first-party analysis."
    }.freeze

    DESCRIPTIONS = {
      "coverage" => "Native coverage: `cmake -S . -B build/coverage -DCMAKE_BUILD_TYPE=Debug -DFERAL_COVERAGE=ON`, then `cmake --build build/coverage --target coverage`; optional `feral coverage`. Reports: coverage/index.html and coverage/cobertura.xml in the build directory.",
      "clang-format" => "Native source formatting: `cmake --build build/native --target format` or `format-check` after configuring; optional `feral format` and `feral format-check`.",
      "clang-tidy" => "Native first-party lint: `cmake --build build/native --target lint` after configuring with a compilation database; requires LLVM run-clang-tidy; optional `feral lint`."
    }.freeze

    def install_source_tool(name)
      native = NATIVE_MODULES.fetch(name)
      edit("module:#{name}", "Install #{name} module", DESCRIPTIONS.fetch(name),
           previous_description: LEGACY_DESCRIPTIONS.fetch(name)) do |document|
        case name
        when "coverage"
          helper = "tools/feral_coverage.rb"
          install_native_source_module(native, retiring: helper)
          retire_legacy_helper(helper)
          document.nodes.grep(CMake::AST::Command).select do |node|
            %w[add_executable add_library].include?(node.name.downcase) &&
              node.arguments.drop(1).any? { |arg| arg.raw.start_with?("src/", "tests/") }
          end.each { |node| apply_coverage(document, node.arguments.first.raw) }
        when "clang-format", "clang-tidy"
          helper = "tools/feral_source_tool.rb"
          # Both old modules share one helper. Migrate all present dependents
          # together before removing it, even if only one module was requested.
          %w[FeralFormat FeralLint].each do |module_name|
            relative = "cmake/#{module_name}.cmake"
            if module_name == native || path_present?(relative)
              install_native_source_module(module_name, retiring: helper)
            end
          end
          retire_legacy_helper(helper)
          if name == "clang-format"
            scaffold(".clang-format", "BasedOnStyle: LLVM\nIndentWidth: 4\nColumnLimit: 100\n")
          else
            scaffold(".clang-tidy", clang_tidy_config)
          end
        end
        include_module(document, native)
      end
    end

    private

    def path_present?(relative)
      full = File.join(@project.root, relative)
      File.exist?(full) || File.symlink?(full)
    end

    def source_module_template(name)
      File.binread(File.join(__dir__, "templates", "cmake", "#{name}.cmake"))
    end

    def generated_source_bytes(relative)
      path = File.join(@project.root, relative)
      unless File.file?(path) && !File.symlink?(path) && File.realpath(path) == path
        raise Error, "not a regular project file: #{relative}"
      end
      File.binread(path)
    end

    def install_native_source_module(name, retiring:)
      relative = "cmake/#{name}.cmake"
      desired = source_module_template(name)
      return scaffold(relative, desired) unless path_present?(relative)
      original = generated_source_bytes(relative)
      return if original == desired
      if Digest::SHA256.hexdigest(original) == LEGACY_DIGESTS.fetch(relative)
        atomic_write(File.join(@project.root, relative), desired)
      elsif path_present?(retiring) || original.include?(File.basename(retiring))
        raise Error, "customized #{relative}; migrate it manually before retiring #{retiring}"
      end
      # Preserve already-native, customized modules, as with other scaffolds.
    end

    def retire_legacy_helper(relative)
      return unless path_present?(relative)
      original = generated_source_bytes(relative)
      unless Digest::SHA256.hexdigest(original) == LEGACY_DIGESTS.fetch(relative)
        raise Error, "customized #{relative}; refusing to delete authored code"
      end
      path = File.join(@project.root, relative)
      @changes[path] = [original, nil, File.stat(path).mode & 0777]
      File.delete(path)
    end

    def include_module(document, name)
      relative = "cmake/#{name}.cmake"
      matches = document.commands(:include).select { |node| node.arguments.first&.raw == relative }
      if matches.empty?
        anchor = document.nodes.grep(CMake::AST::Command).find { |node| node.name.casecmp?("project") }
        raise Error, "missing top-level project" unless anchor
        document.insert_after(anchor, "include(#{relative})")
      elsif matches.length != 1 || !document.nodes.include?(matches.first)
        raise Error, "ambiguous include #{relative}"
      end
    end

    def apply_coverage(document, target)
      ensure_statement(document, "feral_coverage(#{target})", key: ["feral_coverage", target])
    end
  end
end
