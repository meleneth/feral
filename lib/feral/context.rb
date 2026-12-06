module Feral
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
      "android" => ["android", "Debug"]
    }.transform_values(&:freeze).freeze
    CONFIGS = PROFILES.keys.freeze
    LANGUAGES = %w[cpp ruby python vue].freeze
    attr_reader :path, :name, :language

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
      unless data.is_a?(Hash) && [%w[name schema], %w[language name schema]].include?(data.keys.sort) &&
             data["schema"] == 1 && data["name"].is_a?(String) && NAME.match?(data["name"])
        raise Error, "invalid Feralfile schema"
      end
      @name = data["name"].freeze
      @language = data.fetch("language", "cpp")
      raise Error, "unknown project language" unless LANGUAGES.include?(@language)
      @language.freeze
      freeze
    rescue JSON::ParserError, SystemCallError => error
      raise Error, "cannot read project: #{error.message}"
    end

    def root = File.dirname(path)
    def state_path = File.join(root, ".feral", "active")

    def configurations = language == "cpp" ? CONFIGS : %w[default].freeze
    def default_configuration = language == "cpp" ? "debug" : "default"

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
    attr_reader :project, :configuration, :command

    def initialize(project:, configuration:, command:)
      raise Error, "unknown configuration #{configuration}" unless project.configurations.include?(configuration)
      @project = project
      @configuration = configuration.dup.freeze
      @command = command.dup.freeze
      freeze
    end

    def platform = project.language == "cpp" ? Project::PROFILES.fetch(configuration).first : project.language
    def cmake_config = Project::PROFILES.fetch(configuration).last
    def build_dir = File.join(project.root, "build", platform, configuration)
    def configure_prefix
      platform == "browser" ? ["emcmake", "cmake"] : ["cmake"]
    end
    def configure_options
      case configuration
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
      ["feral_bare", command, "--project", project.path, "--configuration", configuration]
    end
  end

  module Context
    class ExplicitResolver
      def resolve(command, options)
        path = options[:project]
        raise Error, "--project and --configuration required in bare mode" unless path && options[:configuration]
        raise Error, "--project must be absolute in bare mode" unless Pathname.new(path).absolute?
        Invocation.new(project: Project.new(path), configuration: options[:configuration], command: command)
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
        Invocation.new(project: project, configuration: config, command: command)
      end
    end
  end
end
