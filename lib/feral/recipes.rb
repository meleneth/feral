require_relative "dependency"

module Feral
  module Recipes
    class Recipe
      attr_reader :name, :target, :requires, :repo, :revision

      def initialize(name, repo, revision, target, package: nil, minimum: nil, installed_target: nil, commands: nil, header_dir: nil, options: {}, requires: [], submodules: nil, after: [], find_package_args: nil)
        @name, @repo, @revision, @target = name, repo, revision, target
        @header_dir, @options = header_dir, options
        @requires, @submodules, @after = requires.dup.freeze, submodules, after
        @find_package_args = find_package_args
        @provider = Dependency.new(package: package, minimum: minimum, target: target, repo: repo,
                                   pin: revision, installed_target: installed_target, commands: commands) if package
        freeze
      end

      def apply(document)
        arg = CMake::AST::Argument
        content = "feral_#{name}"
        statements = []
        # An older SDL_ttf configure may have cached BUILD_SHARED_LIBS=ON.
        # A normal variable takes precedence over that stale cache entry.
        statements << "set(BUILD_SHARED_LIBS OFF)" if name == "sdl_ttf"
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
          statements = statements.take(declaration_index + 1)
          statements << 'set(FERAL_DEPENDENCIES AUTO CACHE STRING "Dependency acquisition")'
          statements << 'if(NOT FERAL_DEPENDENCIES MATCHES "^(AUTO|SYSTEM|SOURCE)$")
  message(FATAL_ERROR "Expected AUTO, SYSTEM or SOURCE")
endif()'
          statements << 'set(MANYFOLD_DEPENDENCIES "${FERAL_DEPENDENCIES}")' if name == "manyfold"
          statements.concat(@provider.branches(fallback))
        end

        # A recipe owns its exact declaration sequence. Never silently replace
        # a conflicting version or a partial prior installation.
        existing = document.commands(:FetchContent_Declare).select do |command|
          command.arguments.first&.raw&.casecmp?(content)
        end
        if existing.any?
          expected = statements.map { |source| CMake::AST.parse(source).nodes.first.to_source }
          actual = document.nodes.reject { |node| node.is_a?(CMake::AST::Token) && node.trivia? }.map(&:to_source)
          if @find_package_args && existing.length == 1
            legacy = expected.dup
            legacy[declaration_index] = fallback_only_declaration
            return if actual.each_cons(legacy.length).any? { |group| group == legacy }
          end
          # Upgrade only the exact legacy SDL_ttf recipe, preserving authored policies.
          if name == "sdl_ttf" && existing.length == 1 &&
             !actual.each_cons(expected.length).any? { |group| group == expected }
            nodes = document.nodes.reject { |node| node.is_a?(CMake::AST::Token) && node.trivia? }
            legacy = expected.drop(1)
            index = actual.each_cons(legacy.length).find_index { |group| group == legacy }
            policies = document.commands(:set).select { |command| command.arguments.first&.raw == "BUILD_SHARED_LIBS" }
            if index && policies.empty?
              document.insert_before(nodes.fetch(index), statements.first)
              return
            end
            cached = 'set(BUILD_SHARED_LIBS OFF CACHE BOOL "Feral dependency policy")'
            if index && index.positive? && actual[index - 1] == cached && policies.one?
              document.replace(nodes.fetch(index - 1), statements.first)
              return
            end
          end
          unless existing.length == 1 && actual.each_cons(expected.length).any? { |group| group == expected }
            raise Error, "conflicting or incomplete recipe #{name}"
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

    CATALOG = {
      "entt" => Recipe.new("entt", "skypjack/entt", "v3.15.0", "EnTT::EnTT", header_dir: "src", package: "EnTT", minimum: "3.15.0"),
      "sml" => Recipe.new("sml", "boost-ext/sml", "v1.1.8", "Boost::sml", header_dir: "include", package: "sml", minimum: "1.1.8", installed_target: "sml::sml"),
      "eventpp" => Recipe.new("eventpp", "wqking/eventpp", "v0.1.3", "eventpp::eventpp", header_dir: "include", package: "eventpp", minimum: "0.1.3"),
      "json" => Recipe.new("json", "nlohmann/json", "v3.11.3", "nlohmann_json::nlohmann_json", options: {"JSON_BuildTests"=>"OFF"}, package: "nlohmann_json", minimum: "3.11.3"),
      "fmt" => Recipe.new("fmt", "fmtlib/fmt", "12.1.0", "fmt::fmt", options: {"FMT_TEST"=>"OFF", "FMT_DOC"=>"OFF"}, package: "fmt", minimum: "12.1.0"),
      "sdl3" => Recipe.new("sdl3", "libsdl-org/SDL", "release-3.4.0", "SDL3::SDL3",
        find_package_args: "3.2.6 CONFIG NAMES SDL3",
        options: {"SDL_TEST_LIBRARY"=>"OFF", "SDL_TESTS"=>"OFF", "SDL_EXAMPLES"=>"OFF", "SDL_SHARED"=>"OFF", "SDL_STATIC"=>"ON"}),
      "sdl_ttf" => Recipe.new("sdl_ttf", "libsdl-org/SDL_ttf", "release-3.2.2", "SDL3_ttf::SDL3_ttf", requires: ["sdl3"], submodules: ["external/freetype"], options: {"SDLTTF_VENDORED"=>"ON", "SDLTTF_HARFBUZZ"=>"OFF", "SDLTTF_PLUTOSVG"=>"OFF", "SDLTTF_SAMPLES"=>"OFF"}),
      "manyfold" => Recipe.new("manyfold", "meleneth/manyfold", "c1ead808f74c7180ff69e959b85bfe284a98d231", nil, package: "Manyfold", minimum: "0.1.0", commands: %w[manyfold_add_library manyfold_embed manyfold_require_ozz], options: {"MANYFOLD_BUILD_TESTS"=>"OFF"}),
      "ozz" => Recipe.new("ozz", "guillaumeblanc/ozz-animation", "0.16.0", "ozz_animation", package: "ozz", minimum: "0.16.0", options: {"ozz_build_tools"=>"OFF", "ozz_build_samples"=>"OFF", "ozz_build_tests"=>"OFF", "ozz_build_howtos"=>"OFF", "ozz_build_fbx"=>"OFF", "ozz_build_gltf"=>"OFF"})
    }.freeze

    def self.fetch(name)
      CATALOG.fetch(name) { raise Error, "unknown recipe #{name}; available: #{(CATALOG.keys + ['catch2']).join(', ')}" }
    end
  end
end
