require_relative "project_layout"

module Feral
  DEFAULT_BUILD_JOBS = 6
  BUILD_JOBS_SHELL = "${CMAKE_BUILD_PARALLEL_LEVEL:-#{DEFAULT_BUILD_JOBS}}".freeze

  class Error < StandardError; end

  class Project
    FILE = "Feralfile"
    NAME = /\A[A-Za-z][A-Za-z0-9_-]*\z/
    PROFILES = {
      "debug" => ["desktop", "Debug"],
      "release" => ["desktop", "Release"],
      "desktop" => ["desktop", "Debug"],
      "desktop-asan" => ["desktop", "Debug"],
      "desktop-ubsan" => ["desktop", "Debug"],
      "desktop-tsan" => ["desktop", "Debug"],
      "desktop-lint" => ["desktop", "Debug"],
      "desktop-coverage" => ["desktop", "Debug"],
      "desktop-tracy" => ["desktop", "RelWithDebInfo"],
      "browser" => ["browser", "Debug"],
      "browser-release" => ["browser", "Release"],
      "android" => ["android", "Debug"]
    }.transform_values(&:freeze).freeze
    CONFIGS = PROFILES.keys.freeze
    LANGUAGES = %w[cpp ruby python vue].freeze
    attr_reader :path, :name, :language, :metadata, :configurations, :default_configuration

    def self.discover(cwd)
      Pathname.new(cwd).expand_path.ascend do |directory|
        candidate = directory.join(FILE)
        return candidate.to_s if candidate.file?
      end
      raise Error, "no Feralfile found"
    end

    def initialize(path)
      @path = File.realpath(path).freeze
      data = JSON.parse(File.binread(@path))
      unless data.is_a?(Hash) && [1, 2, 3].include?(data["schema"]) &&
             data["name"].is_a?(String) && NAME.match?(data["name"])
        raise Error, "invalid Feralfile schema"
      end
      @name = data["name"].freeze
      @language = data.fetch("language", "cpp")
      raise Error, "unknown project language" unless LANGUAGES.include?(@language)
      @language.freeze
      defaults = ProjectLayout.manifest(name, language)
      if data["schema"] == 1
        raise Error, "invalid Feralfile schema" unless [%w[name schema], %w[language name schema]].include?(data.keys.sort)
        data = defaults.merge("schema"=>1)
      elsif data["schema"] == 3
        require_relative "adoption"
        Adoption.validate!(data, defaults)
      else
        raise Error, "invalid Feralfile schema" unless data.keys.sort == defaults.keys.sort
        %w[dependencies build].each do |key|
          raise Error, "unsupported #{key} layout for #{language}" unless data[key] == defaults[key]
        end
      end
      configs = data["configurations"]
      unless configs.is_a?(Array) && !configs.empty? && configs.uniq == configs &&
             (configs - defaults["configurations"]).empty? && configs.include?(data["default_configuration"])
        raise Error, "invalid project configurations"
      end
      @metadata = ProjectLayout.freeze_tree(data)
      @configurations = metadata.fetch("configurations")
      @default_configuration = metadata.fetch("default_configuration")
      freeze
    rescue JSON::ParserError, SystemCallError => error
      raise Error, "cannot read project: #{error.message}"
    end

    def adopted? = metadata["schema"] == 3
    def runtime = metadata.fetch("runtime", {})
    def primary_target
      return name unless adopted?
      runtime["default_target"] || raise(Error, "no unambiguous executable; set runtime.default_target in Feralfile or pass --target")
    end
    def root = File.dirname(path)
    def state_path = File.join(root, ".feral", "active")

    def dependency_layout = metadata.fetch("dependencies")
    def build_layout = metadata.fetch("build")

    def active
      return default_configuration unless File.exist?(state_path)
      value = File.binread(state_path).strip
      raise Error, "invalid active configuration" unless configurations.include?(value)
      value
    end

    def activate(value)
      raise Error, "unknown configuration #{value}" unless configurations.include?(value)
      FileUtils.mkdir_p(File.dirname(state_path))
      require "tempfile"
      Tempfile.create("active", File.dirname(state_path)) do |file|
        file.write(value + "\n")
        file.flush
        File.rename(file.path, state_path)
      end
    end
  end

  class Invocation
    attr_reader :project, :configuration, :command, :target

    def initialize(project:, configuration:, command:, target: nil)
      raise Error, "unknown configuration #{configuration}" unless project.configurations.include?(configuration)
      @project = project
      @configuration = configuration.dup.freeze
      @command = command.dup.freeze
      @target = target&.dup&.freeze
      freeze
    end

    def primary_target = target || project.primary_target
    def platform = project.language == "cpp" ? Project::PROFILES.fetch(configuration).first : project.language
    def cmake_config = Project::PROFILES.fetch(configuration).last
    def build_dir = File.join(project.root, project.build_layout.fetch("root", "build"), platform, configuration)
    def configure_prefix
      platform == "browser" ? ["emcmake", "cmake"] : ["cmake"]
    end
    def configure_options
      case configuration
      when "browser", "browser-release" then return %w[-DFERAL_DEPENDENCIES=SOURCE -DFERAL_SANITIZER=none -DFERAL_COVERAGE=OFF -DFERAL_CLANG_TIDY=OFF -DFERAL_TRACY=OFF]
      when "desktop-coverage" then return ["-DFERAL_COVERAGE=ON", "-DFERAL_SANITIZER=none", "-DFERAL_CLANG_TIDY=OFF"]
      when "desktop-tracy" then return ["-DFERAL_TRACY=ON", "-DFERAL_SANITIZER=none", "-DFERAL_CLANG_TIDY=OFF"]
      when "desktop-asan" then return ["-DFERAL_SANITIZER=address", "-DFERAL_CLANG_TIDY=OFF"]
      when "desktop-ubsan" then return ["-DFERAL_SANITIZER=undefined", "-DFERAL_CLANG_TIDY=OFF"]
      when "desktop-tsan" then return ["-DFERAL_SANITIZER=thread", "-DFERAL_CLANG_TIDY=OFF"]
      when "desktop-lint" then return ["-DFERAL_SANITIZER=none", "-DFERAL_CLANG_TIDY=ON"]
      end
      return [] unless platform == "android"
      raise Error, "Android toolchain selection is not implemented yet"
    end

    def bare_argv
      ["feral_bare", command, "--project", project.path, "--configuration", configuration] + (target ? ["--target", target] : [])
    end
  end

  module Context
    class ExplicitResolver
      def resolve(command, options)
        path = options[:project]
        raise Error, "--project and --configuration required in bare mode" unless path && options[:configuration]
        raise Error, "--project must be absolute in bare mode" unless Pathname.new(path).absolute?
        Invocation.new(project: Project.new(path), configuration: options[:configuration], command: command, target: options[:target])
      end
    end

    class AmbientResolver
      def initialize(cwd:, env:)
        @cwd, @env = cwd, env
      end

      def resolve(command, options)
        path = options[:project] || @env["FERAL_PROJECT"] || Project.discover(@cwd)
        project = Project.new(File.expand_path(path, @cwd))
        config = options[:configuration] || @env["FERAL_CONFIGURATION"] || project.active
        Invocation.new(project: project, configuration: config, command: command, target: options[:target])
      end
    end
  end
end
