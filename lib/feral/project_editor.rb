require "tempfile"

module Feral
  class ProjectEditor
    include GeneratedContent
    include Engineering
    include Profiling
    include SourceTools
    include DebianPackaging
    include WindowsCrossBuild
    include Android
    include Browser
    include ReleasePackaging
    ARG = CMake::AST::Argument
    DEPENDENCY = /\A([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)@([A-Za-z0-9_.\/-]+)\z/

    def initialize(project)
      @project = project
      @path = File.join(project.root, "CMakeLists.txt")
    end

    def library(name)
      validate_name(name)
      edit("library:#{name}", "Add library #{name}", "Static library `#{name}`; implementation in `src/#{name}/`. Link with `feral link TARGET #{name}`.") do |document|
        path = "src/#{name}/#{name}.cpp"
        declarations = document.commands.select { |c| %w[add_library add_executable].include?(c.name.downcase) && c.arguments.first&.raw == name }
        if declarations.any?
          unless declarations.length == 1 && declarations.first.name.casecmp?("add_library") &&
                 declarations.first.arguments.map(&:raw) == [name, "STATIC", path]
            raise Error, "target #{name} already exists with a different declaration"
          end
          raise Error, "missing library source #{path}" unless File.file?(File.join(@project.root, path))
          ensure_library_public_headers(document, name)
          next
        end
        full = File.join(@project.root, path)
        raise Error, "source already exists: #{path}" if File.exist?(full)
        document.append_command(:add_library, name, "STATIC", path)
        ensure_library_public_headers(document, name)
        document.append_block(<<~CMAKE)
          if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
            target_compile_options(#{name} PRIVATE -Wall -Wextra -Wpedantic -Werror)
          endif()
        CMAKE
        if File.file?(File.join(@project.root, "cmake/FeralQuality.cmake"))
          apply_quality(document, name)
        end
        if File.file?(File.join(@project.root, "cmake/FeralCoverage.cmake"))
          apply_coverage(document, name)
        end
        scaffold(path, "namespace #{name.tr('-', '_')} { void placeholder() {} }\n")
      end
    end

    def dependency(spec)
      match = DEPENDENCY.match(spec)
      raise Error, "expected OWNER/REPO@REVISION" unless match
      owner, repo, revision = match.captures
      name = repo.downcase.tr("-", "_").tr(".", "_")
      validate_name(name)
      raise Error, "dependency revision must not be a moving branch" if %w[main master HEAD].include?(revision)
      edit("dependency:#{name}", "Add dependency #{owner}/#{repo}", "FetchContent dependency `#{owner}/#{repo}` at `#{revision}`.") { |document| add_dependency(document, name, owner, repo, revision) }
    end

    def link(target, dependency)
      validate_name(target)
      edit("link:#{target}:#{dependency}", "Link #{target} to #{dependency}", "`#{target}` privately links `#{dependency}`.") { |document| document.target(target).links.add(ARG.word(dependency)) }
    end

    def use(name, target: nil)
      Modules.fetch(name).install(self, @project, target: target)
    end

    def use_recipe(name, target: nil)
      recipe = Recipes.fetch(name)
      raise Error, "#{name} exposes build functions rather than a link target" if target && !recipe.target
      CMake::AST.parse_file(@path).target(target || @project.primary_target).declaration if recipe.target
      recipe.requires.each { |dependency| install_recipe(dependency) }
      consumer = target || @project.primary_target
      key = recipe.target ? "use:#{name}:#{consumer}" : "use:#{name}"
      detail = recipe.target ? "Recipe `#{name}` (`#{recipe.revision}`) links `#{recipe.target}` to `#{consumer}`." : "Recipe `#{name}` (`#{recipe.revision}`) provides build-time functions."
      previous = recipe.previous_revision && detail.sub("(`#{recipe.revision}`)", "(`#{recipe.previous_revision}`)")
      edit(key, "Install #{name} recipe", detail, previous_description: previous) do |document|
        recipe.apply(document)
        if recipe.target
          document.target(target || @project.primary_target).links.add(ARG.word(recipe.target))
        elsif target
          raise Error, "#{name} exposes build functions rather than a link target"
        end
      end
    end

    def install_recipe(name)
      recipe = Recipes.fetch(name)
      recipe.requires.each { |dependency| install_recipe(dependency) }
      # A directly used recipe already has its own installation documentation.
      document = CMake::AST.parse_file(@path)
      present = document.commands(:FetchContent_Declare).any? { |c| c.arguments.first&.raw == "feral_#{name}" }
      if present
        before = document.to_source
        recipe.apply(document) # Verify or recognize an exact legacy recipe.
        return if document.to_source == before
      end
      detail = "Recipe `#{name}` (`#{recipe.revision}`) provides #{recipe.target ? "`#{recipe.target}`" : "build-time functions"}."
      previous = recipe.previous_revision && detail.sub("(`#{recipe.revision}`)", "(`#{recipe.previous_revision}`)")
      edit("use:#{name}", "Install #{name} prerequisite", detail, previous_description: previous) do |doc|
        recipe.apply(doc)
      end
    end

    # Upgrade capabilities already present, without creating new bindings.
    # Each use/recipe edit remains an independent transaction and fails closed
    # on customized source rather than guessing how to rewrite it.
    def upgrade_dependencies
      GitRepository.new(@project.root).assert_clean!
      results = []
      document = CMake::AST.parse_file(@path)
      minimums = document.commands(:cmake_minimum_required)
      if minimums.one? && document.nodes.include?(minimums.first) &&
         minimums.first.arguments.map(&:raw) == %w[VERSION 3.24]
        version = DependencyVersions::CMAKE_MINIMUM
        edit("native-cmake-baseline", "Update native CMake baseline", "Native CMake #{version} or newer.") do |doc|
          doc.replace(doc.commands(:cmake_minimum_required).first, "cmake_minimum_required(VERSION #{version})")
        end
        results << "cmake: #{version}"
      end
      Recipes::CATALOG.each do |name, recipe|
        document = CMake::AST.parse_file(@path)
        next unless document.commands(:FetchContent_Declare).any? { |command| command.arguments.first&.raw == "feral_#{name}" }
        targets = document.nodes.grep(CMake::AST::Command).filter_map do |command|
          next unless recipe.target && command.name.casecmp?("target_link_libraries")
          args = command.arguments.map(&:raw)
          args.first if args.drop(1).include?(recipe.target)
        end.uniq
        if targets.empty?
          install_recipe(name)
        else
          targets.each { |target| use_recipe(name, target: target) }
        end
        results << "#{name}: #{recipe.revision}"
      end
      document = CMake::AST.parse_file(@path)
      if document.commands(:FetchContent_Declare).any? { |command| command.arguments.first&.raw == "catch2" }
        catch2
        results << "catch2: #{DependencyVersions.fetch("catch2").tag}"
      end
      tracy_targets = document.nodes.grep(CMake::AST::Command).filter_map do |command|
        command.arguments.first&.raw if command.name.casecmp?("feral_tracy")
      end.uniq
      tracy_targets.each { |target| tracy(target: target) }
      results << "tracy: #{DependencyVersions.fetch("tracy").tag}" unless tracy_targets.empty?
      results
    end

    def catch2
      release = DependencyVersions.fetch("catch2")
      detail = "Catch2 #{release.tag}; run `feral test` or CTest. Tests live in `tests/`."
      previous = detail.sub(release.tag, release.previous_tag)
      edit("catch2", "Install Catch2 testing", detail, previous_description: previous) do |document|
        target = "#{@project.name}_smoke"
        already_linked = document.commands(:target_link_libraries).any? do |command|
          args = command.arguments.map(&:raw)
          args.first == target && args.include?("Catch2::Catch2WithMain")
        end
        owner, repo = release.repo.split("/")
        add_dependency(document, "catch2", owner, repo, release.tag, previous_revision: release.previous_tag)
        document.target(target).links.add(ARG.word("Catch2::Catch2WithMain"))
        next if already_linked # Preserve authored tests when upgrading an installed capability.
        path = File.join(@project.root, "tests/smoke.cpp")
        old = File.binread(path)
        stub = "int main() { return 0; }\n"
        test = "#include <catch2/catch_test_macros.hpp>\nTEST_CASE(\"generated project smoke test\") { REQUIRE(1 + 1 == 2); }\n"
        unless old == test
          raise Error, "refusing to overwrite customized smoke test" unless old == stub
          @replaced[path] = old
          atomic_write(path, test)
        end
      end
    end

    private

    # Public headers are part of the library target's usage requirements:
    # both the library itself and targets linking it must find include/.
    # Repair older generated libraries without touching their sources or
    # rewriting authored include directories. Only unconditional PUBLIC
    # declarations satisfy this contract.
    def ensure_library_public_headers(document, name)
      root = %q{"${CMAKE_CURRENT_SOURCE_DIR}/include"}
      equivalent_roots = [root, root.delete('"'), "include", %q{"include"}]
      present = document.nodes.grep(CMake::AST::Command).any? do |command|
        next false unless command.name.casecmp?("target_include_directories")
        args = command.arguments.map(&:raw)
        next false unless args.shift == name
        scope = nil
        args.any? do |arg|
          scope = arg if %w[PRIVATE PUBLIC INTERFACE].include?(arg)
          scope == "PUBLIC" && equivalent_roots.include?(arg)
        end
      end
      document.append_command(:target_include_directories, name, "PUBLIC", root) unless present
    end

    def validate_name(name)
      raise Error, "invalid target name" unless /\A[A-Za-z][A-Za-z0-9_]*\z/.match?(name)
    end

    def add_dependency(document, name, owner, repo, revision, previous_revision: nil)
      url = "https://github.com/#{owner}/#{repo}.git"
      expected = [name, "GIT_REPOSITORY", ARG.literal(url).to_source, "GIT_TAG", ARG.literal(revision).to_source]
      matches = document.commands(:FetchContent_Declare).select { |c| c.arguments.first&.raw&.casecmp?(name) }
      if matches.any?
        declaration = matches.first
        legacy = previous_revision && expected[0...-1] + [ARG.literal(previous_revision).to_source]
        actual = declaration.arguments.map(&:raw)
        unless matches.one? && (actual == expected || actual == legacy)
          raise Error, "conflicting dependency declaration for #{name}: expected #{expected.join(' ')}, found #{actual.join(' ')}"
        end
        populations = document.commands(:FetchContent_MakeAvailable).select do |command|
          command.arguments.any? { |arg| arg.raw.casecmp?(name) }
        end
        unless document.nodes.include?(declaration) && populations.length == 1 &&
               document.nodes.include?(populations.first) && populations.first.arguments.map(&:raw) == [name]
          raise Error, "ambiguous dependency population for #{name}"
        end
        population = populations.first
        if document.nodes.index(population) < document.nodes.index(declaration)
          document.move_after(population, declaration)
        end
        document.replace(declaration, "FetchContent_Declare(#{expected.join(' ')})") if actual == legacy
        return
      end
      # Dependency declarations must precede all generated target declarations.
      anchor = document.nodes.find { |n| n.is_a?(CMake::AST::Command) && n.name.casecmp?("project") }
      raise Error, "no top-level project command" unless anchor
      include_command = document.commands(:include).find { |c| c.arguments.first&.raw == "FetchContent" }
      unless include_command
        include_command = document.insert_after(anchor, "include(FetchContent)").grep(CMake::AST::Command).last
      end
      raise Error, "conditional FetchContent include" unless document.nodes.include?(include_command)
      declaration = document.insert_after(include_command, "FetchContent_Declare(#{expected.join(' ')})").grep(CMake::AST::Command).last
      document.insert_after(declaration, "FetchContent_MakeAvailable(#{name})")
    end

    def edit(key, message, description, previous_description: nil)
      repository = GitRepository.new(@project.root)
      @changes = {}
      @replaced = {}
      repository.transaction(message, changes: @changes) do
        document = CMake::AST.parse_file(@path) if @project.language == "cpp"
        before = document&.to_source
        yield document
        atomic_write(@path, document.to_source) if document && before != document.to_source
        path = File.join(@project.root, "README.md")
        original = File.file?(path) ? File.binread(path) : Documentation.bootstrap(@project.name, @project.language)
        updated = Documentation.add(original, key, description, previous: previous_description)
        if key == "native-cmake-baseline"
          updated = updated.sub("## Development\n\nCMake 3.24+, C++20 compiler, Git.",
                                "## Development\n\nCMake #{DependencyVersions::CMAKE_MINIMUM}+, C++20 compiler, Git.")
        end
        if File.file?(path)
          atomic_write(path, updated) unless File.binread(path) == updated
        else
          scaffold("README.md", updated)
        end
      end
    end

    def atomic_write(path, content)
      raise Error, "refusing to replace symlink" if File.symlink?(path)
      original = File.binread(path)
      @changes[path] = [original, content]
      Tempfile.create("feral-edit", File.dirname(path)) do |file|
        file.binmode
        file.write(content)
        file.flush
        file.chmod(File.stat(path).mode & 0777)
        File.rename(file.path, path)
      end
    end
  end
end
