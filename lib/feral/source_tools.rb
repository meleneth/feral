module Feral
  module SourceTools
    def install_source_tool(name)
      details = {
        "coverage" => "Run `feral coverage` for native GCC/gcovr HTML and Cobertura reports in the desktop-coverage build.",
        "clang-format" => "Run `feral format` to rewrite first-party sources or `feral format-check` to verify them.",
        "clang-tidy" => "Run `feral lint` for compilation-database-based first-party analysis."
      }
      edit("module:#{name}", "Install #{name} module", details.fetch(name)) do |document|
        case name
        when "coverage"
          scaffold("cmake/FeralCoverage.cmake", coverage_module)
          scaffold("tools/feral_coverage.rb", coverage_script)
          include_module(document, "FeralCoverage")
          document.nodes.grep(CMake::AST::Command).select do |node|
            %w[add_executable add_library].include?(node.name.downcase) &&
              node.arguments.drop(1).any? { |arg| arg.raw.start_with?("src/", "tests/") }
          end.each { |node| apply_coverage(document, node.arguments.first.raw) }
        when "clang-format"
          scaffold(".clang-format", "BasedOnStyle: LLVM\nIndentWidth: 4\nColumnLimit: 100\n")
          scaffold("tools/feral_source_tool.rb", source_script)
          scaffold("cmake/FeralFormat.cmake", format_module)
          include_module(document, "FeralFormat")
        when "clang-tidy"
          scaffold(".clang-tidy", clang_tidy_config)
          scaffold("tools/feral_source_tool.rb", source_script)
          scaffold("cmake/FeralLint.cmake", lint_module)
          include_module(document, "FeralLint")
        else
          raise Error, "unknown source module #{name}"
        end
      end
    end

    private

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

    def coverage_module
      <<~'CMAKE'
        include_guard(GLOBAL)
        option(FERAL_COVERAGE "Enable first-party GCC coverage" OFF)
        if(FERAL_COVERAGE)
          if(CMAKE_CROSSCOMPILING OR NOT CMAKE_CXX_COMPILER_ID STREQUAL "GNU")
            message(FATAL_ERROR "Feral coverage requires native GCC")
          endif()
          find_program(FERAL_GCOVR gcovr REQUIRED NO_CMAKE_FIND_ROOT_PATH)
          find_program(FERAL_GCOV gcov REQUIRED NO_CMAKE_FIND_ROOT_PATH)
          find_program(FERAL_COVERAGE_RUBY ruby REQUIRED NO_CMAKE_FIND_ROOT_PATH)
          add_custom_target(coverage
            COMMAND "${FERAL_COVERAGE_RUBY}" "${CMAKE_CURRENT_LIST_DIR}/../tools/feral_coverage.rb"
              "${CMAKE_SOURCE_DIR}" "${CMAKE_BINARY_DIR}" "${CMAKE_CTEST_COMMAND}"
              "${FERAL_GCOVR}" "${FERAL_GCOV}" "$<CONFIG>"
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
      CMAKE
    end

    def coverage_script
      <<~'RUBY'
        require "fileutils"
        root, build, ctest, gcovr, gcov, config = ARGV
        abort "expected coverage arguments" unless ARGV.length == 6
        root, build = File.realpath(root), File.realpath(build)
        abort "coverage requires separate build directory" if root == build
        Dir.glob(File.join(build, "**", "*.gcda")).each { |path| File.delete(path) }
        report = File.join(build, "coverage")
        FileUtils.mkdir_p(report)
        %w[index.html cobertura.xml].each { |name| FileUtils.rm_f(File.join(report, name)) }
        abort "CTest failed" unless system(ctest, "--test-dir", build, "-C", config, "--output-on-failure", "--no-tests=error")
        abort "gcovr failed" unless system(gcovr, "--root", root, "--gcov-executable", gcov,
          "--filter", Regexp.escape(root) + "/(src|include)/",
          "--html-details", File.join(report, "index.html"),
          "--xml", File.join(report, "cobertura.xml"), build)
      RUBY
    end

    def format_module
      <<~'CMAKE'
        include_guard(GLOBAL)
        foreach(operation IN ITEMS format format-check)
          add_custom_target(${operation}
            COMMAND ruby "${CMAKE_CURRENT_LIST_DIR}/../tools/feral_source_tool.rb"
              "${operation}" "${CMAKE_SOURCE_DIR}" "${CMAKE_BINARY_DIR}"
            USES_TERMINAL VERBATIM)
        endforeach()
      CMAKE
    end

    def lint_module
      <<~'CMAKE'
        include_guard(GLOBAL)
        add_custom_target(lint
          COMMAND ruby "${CMAKE_CURRENT_LIST_DIR}/../tools/feral_source_tool.rb"
            lint "${CMAKE_SOURCE_DIR}" "${CMAKE_BINARY_DIR}"
          USES_TERMINAL VERBATIM)
      CMAKE
    end

    def source_script
      <<~'RUBY'
        require "json"
        operation, root, build = ARGV
        abort "expected operation, source root and build directory" unless ARGV.length == 3
        root = File.realpath(root)
        build = File.realpath(build)
        roots = %w[src include tests].map { |dir| File.join(root, dir) }
        owned = ->(path) { roots.any? { |dir| path.start_with?(dir + File::SEPARATOR) } }
        files = roots.flat_map { |dir| Dir.glob(File.join(dir, "**", "*.{c,cc,cpp,cxx,h,hh,hpp,hxx}")) }
                     .select { |path| File.file?(path) && owned.call(File.realpath(path)) }.uniq.sort
        case operation
        when "format", "format-check"
          abort "no first-party source files" if files.empty?
          flags = operation == "format" ? ["-i"] : ["--dry-run", "--Werror"]
          files.each_slice(64) do |batch|
            abort "#{operation} failed" unless system("clang-format", *flags, *batch)
          end
        when "lint"
          database = JSON.parse(File.binread(File.join(build, "compile_commands.json")))
          units = database.filter_map do |entry|
            path = File.expand_path(entry.fetch("file"), entry.fetch("directory"))
            File.realpath(path) if File.file?(path) && owned.call(File.realpath(path))
          end.uniq.sort
          abort "no first-party translation units" if units.empty?
          units.each do |unit|
            abort "lint failed" unless system("clang-tidy", "-p", build, "--warnings-as-errors=*", unit)
          end
        else
          abort "unknown source operation"
        end
      RUBY
    end
  end
end
