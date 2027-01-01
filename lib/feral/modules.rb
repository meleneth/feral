module Feral
  module Modules
    class Entry
      attr_reader :name, :kind, :languages, :scope, :requires, :summary, :usage

      def initialize(name:, kind:, scope:, summary:, usage:, requires: [], languages: ["cpp"], &installer)
        @name, @kind, @scope = name.freeze, kind.freeze, scope.freeze
        @languages = languages.map(&:freeze).freeze
        @requires = requires.map(&:freeze).freeze
        @summary, @usage = summary.freeze, usage.freeze
        @installer = installer
        freeze
      end

      def install(editor, project, target: nil)
        raise Error, "#{name} is unsupported for #{project.language}" unless languages.include?(project.language)
        if target && scope != "target"
          raise Error, "#{name} does not accept --target"
        end
        @installer.call(editor, target)
      end

      def info
        [
          "#{name} (#{kind})",
          summary,
          "Languages: #{languages.join(', ')}",
          "Scope: #{scope}",
          "Prerequisites: #{requires.empty? ? 'none' : requires.join(', ')}",
          "Install: feral use #{name}#{scope == 'target' ? ' [--target TARGET]' : ''}",
          "Usage: #{usage}"
        ].join("\n")
      end
    end

    BUILTINS = [
      Entry.new(name: "release", kind: "module", scope: "project", summary: "Local release archives, SHA-256 and versioned manifests", usage: "Edit packaging/release.json; feral release") { |editor, _| editor.release_packaging },
      Entry.new(name: "browser", kind: "module", scope: "project", summary: "Standalone Emscripten browser build and local static serving", usage: "feral build --configuration browser-release") { |editor, _| editor.browser },
      Entry.new(name: "android", kind: "module", scope: "project", summary: "Standalone SDL3 Android SDK/NDK/Gradle APK scaffold or existing Android project adoption", usage: "feral build --configuration android") { |editor, _| editor.android },
      Entry.new(name: "windows-amd64", kind: "module", scope: "project", summary: "Docker MinGW-w64 Windows AMD64 Release cross-build", usage: "feral cross-build") { |editor, _| editor.windows_amd64 },
      Entry.new(name: "vulkan", kind: "module", scope: "target", summary: "Native Vulkan 1.2 SDK, offline shaders and Debian packages", usage: "feral use vulkan --target TARGET; feral_compile_shader(TARGET SOURCE OUTPUT)") { |editor, target| editor.vulkan(target: target) },
      Entry.new(name: "deb", kind: "module", scope: "project", summary: "Native Debian binary packaging through CPack", usage: "Edit packaging/debian/metadata.cmake; feral package") { |editor, _| editor.deb },
      Entry.new(name: "quality", kind: "module", scope: "project", summary: "Strict compiler diagnostics and sanitizer profiles", usage: "feral activate desktop-asan; feral test") { |editor, _| editor.quality },
      Entry.new(name: "docker", kind: "module", scope: "project", summary: "Language-aware Debian build container", usage: "docker build -t project .", languages: %w[cpp ruby python vue]) { |editor, _| editor.docker },
      Entry.new(name: "gitlab", kind: "module", scope: "project", summary: "GitLab build and test matrix", usage: "Use the generated .gitlab-ci.yml", requires: ["quality"]) { |editor, _| editor.ci },
      Entry.new(name: "catch2", kind: "module", scope: "project", summary: "Catch2 #{DependencyVersions.fetch("catch2").tag} and CTest integration", usage: "feral test") { |editor, _| editor.catch2 },
      Entry.new(name: "tracy", kind: "module", scope: "target", summary: "Opt-in Tracy #{DependencyVersions.fetch("tracy").tag} profiling", usage: "feral activate desktop-tracy; feral run") { |editor, target| editor.tracy(target: target) },
      Entry.new(name: "coverage", kind: "module", scope: "project", summary: "GCC/gcovr native coverage reports", usage: "feral coverage") { |editor, _| editor.install_source_tool("coverage") },
      Entry.new(name: "clang-format", kind: "module", scope: "project", summary: "First-party source formatting", usage: "feral format; feral format-check") { |editor, _| editor.install_source_tool("clang-format") },
      Entry.new(name: "clang-tidy", kind: "module", scope: "project", summary: "Compilation-database-based linting", usage: "feral lint") { |editor, _| editor.install_source_tool("clang-tidy") }
    ].freeze

    RECIPES = Recipes::CATALOG.values.map do |recipe|
      Entry.new(name: recipe.name, kind: recipe.name == "manyfold" ? "module" : "recipe",
        scope: recipe.target ? "target" : "project", requires: recipe.requires,
        summary: "#{recipe.repo} at #{recipe.revision}",
        usage: recipe.target ? "Links #{recipe.target} to the selected target" : "feral assets NAME --target TARGET") do |editor, target|
        editor.use_recipe(recipe.name, target: target)
      end
    end.freeze

    CATALOG = (BUILTINS + RECIPES).to_h { |entry| [entry.name, entry] }.freeze

    def self.all = CATALOG.values.sort_by(&:name)
    def self.fetch(name)
      CATALOG.fetch(name) { raise Error, "unknown module #{name}; see feral modules" }
    end
  end
end
