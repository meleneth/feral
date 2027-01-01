require_relative "dependency"
require_relative "dependency_versions"

module Feral
  module Recipes
    class Recipe
      attr_reader :name, :target, :requires, :repo, :revision

      def initialize(name, repo, revision, target, package: nil, minimum: nil, installed_target: nil, commands: nil, header_dir: nil, options: {}, requires: [], submodules: nil, after: [], find_package_args: nil, provider_variable: nil, requires_provider: nil, legacy: nil)
        @name, @repo, @revision, @target = name, repo, revision, target
        @header_dir, @options = header_dir, options
        @requires, @submodules, @after = requires.dup.freeze, submodules, after
        @find_package_args = find_package_args
        @legacy = legacy
        @provider = Dependency.new(package: package, minimum: minimum, target: target, repo: repo,
                                   pin: revision, installed_target: installed_target, commands: commands,
                                   provider_variable: provider_variable, requires_provider: requires_provider) if package
        freeze
      end

      def plan
        arg = CMake::AST::Argument
        content = "feral_#{name}"
        statements = []
        # An older SDL_ttf configure may have cached BUILD_SHARED_LIBS=ON.
        # A normal variable takes precedence over that stale cache entry.
        statements << "set(BUILD_SHARED_LIBS OFF)" if name == "sdl_ttf" && !@provider
        @options.each do |key, value|
          statements << "set(#{key} #{value} CACHE BOOL \"Feral dependency policy\")"
        end
        # SOURCE_SUBDIR points at a deliberately nonexistent directory for
        # header-only recipes, preventing upstream examples/tests from being added.
        declaration = "FetchContent_Declare(#{content} GIT_REPOSITORY #{arg.literal("https://github.com/#{@repo}.git").to_source} GIT_TAG #{arg.literal(@revision).to_source}"
        declaration += " SOURCE_SUBDIR feral_header_only_no_cmake" if @header_dir
        declaration += " GIT_SUBMODULES #{@submodules.join(' ')}" if @submodules
        declaration_index = statements.length
        fallback_only_declaration = declaration + ")"
        declaration += " FIND_PACKAGE_ARGS #{@find_package_args}" if @find_package_args
        statements << declaration + ")"
        statements << "FetchContent_MakeAvailable(#{content})"
        if @header_dir
          statements << "add_library(#{content}_headers INTERFACE)"
          path = '$' + "{#{content}_SOURCE_DIR}/#{@header_dir}"
          statements << "target_include_directories(#{content}_headers SYSTEM INTERFACE \"#{path}\")"
          statements << "add_library(#{target} ALIAS #{content}_headers)"
        end

        statements.concat(@after)

        if @provider
          fallback = statements.drop(declaration_index + 1)
          fallback.unshift("set(BUILD_SHARED_LIBS OFF)") if name == "sdl_ttf"
          statements = statements.take(declaration_index + 1)
          statements << 'set(FERAL_DEPENDENCIES AUTO CACHE STRING "Dependency acquisition")'
          statements << 'if(NOT FERAL_DEPENDENCIES MATCHES "^(AUTO|SYSTEM|SOURCE)$")
  message(FATAL_ERROR "Expected AUTO, SYSTEM or SOURCE")
endif()'
          statements << 'set(MANYFOLD_DEPENDENCIES "${FERAL_DEPENDENCIES}")' if name == "manyfold"
          statements.concat(@provider.branches(fallback))
        end

        [statements, declaration_index, fallback_only_declaration]
      end

      def previous_revision = @legacy&.revision

      def legacy_sequences
        statements, declaration_index, fallback = plan
        variants = [statements]
        if @find_package_args
          variant = statements.dup
          variant[declaration_index] = fallback
          variants << variant
        end
        if name == "sdl_ttf" && !@provider
          variants << statements.drop(1)
          variants << ['set(BUILD_SHARED_LIBS OFF CACHE BOOL "Feral dependency policy")', *statements.drop(1)]
        end
        variants.map { |variant| normalize(variant) }
      end

      def normalize(statements)
        statements.map { |source| CMake::AST.parse(source).nodes.first.to_source }
      end

      def apply(document)
        statements, declaration_index, fallback_only_declaration = plan
        content = "feral_#{name}"
        # A recipe owns its exact declaration sequence. Never silently replace
        # a conflicting version or a partial prior installation.
        existing = document.commands(:FetchContent_Declare).select do |command|
          command.arguments.first&.raw&.casecmp?(content)
        end
        if existing.any?
          expected = normalize(statements)
          nodes = document.nodes.reject { |node| node.is_a?(CMake::AST::Token) && node.trivia? }
          actual = nodes.map(&:to_source)
          if existing.one? && @legacy
            @legacy.legacy_sequences.each do |sequence|
              index = actual.each_cons(sequence.length).find_index { |group| group == sequence }
              next unless index
              old = nodes.slice(index, sequence.length)
              if name == "sdl_ttf"
                policies = document.commands(:set).select { |command| command.arguments.first&.raw == "BUILD_SHARED_LIBS" }
                # The old no-policy variant is legal only if no custom policy
                # was added. Never consume a suffix of a customized recipe.
                next unless policies.all? { |policy| old.include?(policy) }
              end
              statements.each { |source| document.insert_before(old.first, source) }
              old.each { |node| document.remove(node) }
              return
            end
          end
          if @find_package_args && existing.length == 1
            legacy = expected.dup
            legacy[declaration_index] = fallback_only_declaration
            return if actual.each_cons(legacy.length).any? { |group| group == legacy }
          end
          unless existing.length == 1 && actual.each_cons(expected.length).any? { |group| group == expected }
            pins = existing.map do |command|
              args = command.arguments.map(&:raw)
              key = args.index("GIT_TAG")
              key ? args[key + 1] : "(missing GIT_TAG)"
            end
            raise Error, "conflicting or incomplete recipe #{name}: expected #{@repo}@#{@revision}, found #{pins.join(', ')}; only exact generated legacy recipes can be upgraded automatically"
          end
          return
        end
        # Insert before application targets, after earlier dependency recipes.
        anchor = document.nodes.find { |node| node.is_a?(CMake::AST::Command) && %w[add_executable add_library].include?(node.name.downcase) }
        # Header-only recipes introduce library declarations themselves, so
        # prefer the original application declaration as the stable anchor.
        project = document.commands(:project).first
        app = document.nodes.find { |node| node.is_a?(CMake::AST::Command) && node.name.casecmp?("add_executable") && node.arguments.first&.raw == project&.arguments&.first&.raw }
        anchor = app || anchor
        raise Error, "no top-level application target" unless anchor
        includes = document.commands(:include).select { |command| command.arguments.first&.raw == "FetchContent" }
        if includes.empty?
          document.insert_before(anchor, "include(FetchContent)")
        elsif includes.length != 1 || !document.nodes.include?(includes.first) ||
              document.nodes.index(includes.first) >= document.nodes.index(anchor)
          raise Error, "ambiguous FetchContent include"
        end
        statements.each { |source| document.insert_before(anchor, source) }
      end
    end

    def self.versioned(name, target, **options)
      release = DependencyVersions.fetch(name)
      options[:minimum] = release.minimum if options[:package]
      legacy = nil
      if release.previous_tag
        previous = options.dup
        previous[:minimum] = release.previous_minimum if previous[:package]
        if name == "sdl3" || name == "sdl_ttf"
          # Historical SDL recipes used a different acquisition mechanism.
          %i[package minimum provider_variable requires_provider].each { |key| previous.delete(key) }
          previous[:find_package_args] = "3.2.6 CONFIG NAMES SDL3" if name == "sdl3"
        end
        legacy = Recipe.new(name, release.repo, release.previous_tag, target, **previous)
      end
      Recipe.new(name, release.repo, release.tag, target, **options, legacy: legacy)
    end

    CATALOG = {
      "entt" => versioned("entt", "EnTT::EnTT", header_dir: "src", package: "EnTT"),
      "sml" => versioned("sml", "Boost::sml", header_dir: "include", package: "sml", installed_target: "sml::sml"),
      "eventpp" => versioned("eventpp", "eventpp::eventpp", header_dir: "include", package: "eventpp"),
      "json" => versioned("json", "nlohmann_json::nlohmann_json", options: {"JSON_BuildTests"=>"OFF"}, package: "nlohmann_json"),
      "fmt" => versioned("fmt", "fmt::fmt", options: {"FMT_TEST"=>"OFF", "FMT_DOC"=>"OFF"}, package: "fmt"),
      "sdl3" => versioned("sdl3", "SDL3::SDL3", package: "SDL3", provider_variable: "FERAL_SDL3_PROVIDER",
        options: {"SDL_TEST_LIBRARY"=>"OFF", "SDL_TESTS"=>"OFF", "SDL_EXAMPLES"=>"OFF", "SDL_SHARED"=>"OFF", "SDL_STATIC"=>"ON"}),
      "sdl_ttf" => versioned("sdl_ttf", "SDL3_ttf::SDL3_ttf", package: "SDL3_ttf", requires_provider: "FERAL_SDL3_PROVIDER",
        requires: ["sdl3"], submodules: ["external/freetype"], options: {"SDLTTF_VENDORED"=>"ON", "SDLTTF_HARFBUZZ"=>"OFF", "SDLTTF_PLUTOSVG"=>"OFF", "SDLTTF_SAMPLES"=>"OFF"}),
      "manyfold" => versioned("manyfold", nil, package: "Manyfold", commands: %w[manyfold_add_library manyfold_embed manyfold_require_ozz], options: {"MANYFOLD_BUILD_TESTS"=>"OFF"}),
      "ozz" => versioned("ozz", "ozz_animation", package: "ozz", options: {"ozz_build_tools"=>"OFF", "ozz_build_samples"=>"OFF", "ozz_build_tests"=>"OFF", "ozz_build_howtos"=>"OFF", "ozz_build_fbx"=>"OFF", "ozz_build_gltf"=>"OFF"})
    }.freeze

    def self.fetch(name)
      CATALOG.fetch(name) { raise Error, "unknown recipe #{name}; available: #{(CATALOG.keys + ['catch2']).join(', ')}" }
    end
  end
end
