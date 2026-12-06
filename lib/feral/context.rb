module Feral
  class Error < StandardError; end

  class Project
    FILE = "Feralfile"
    NAME = /\A[A-Za-z][A-Za-z0-9_-]*\z/
    CONFIGS = %w[debug release].freeze
    attr_reader :path, :name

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
      unless data.is_a?(Hash) && data.keys.sort == %w[name schema] &&
             data["schema"] == 1 && data["name"].is_a?(String) && NAME.match?(data["name"])
        raise Error, "invalid Feralfile schema"
      end
      @name = data["name"].freeze
      freeze
    rescue JSON::ParserError, SystemCallError => error
      raise Error, "cannot read project: #{error.message}"
    end

    def root = File.dirname(path)
    def state_path = File.join(root, ".feral", "active")

    def active
      return "debug" unless File.exist?(state_path)
      value = File.binread(state_path).strip
      raise Error, "invalid active configuration" unless CONFIGS.include?(value)
      value
    end

    def activate(value)
      raise Error, "unknown configuration #{value}" unless CONFIGS.include?(value)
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
      raise Error, "unknown configuration #{configuration}" unless Project::CONFIGS.include?(configuration)
      @project = project
      @configuration = configuration.dup.freeze
      @command = command.dup.freeze
      freeze
    end

    def build_dir = File.join(project.root, "build", "desktop", configuration)
    def cmake_config = configuration == "debug" ? "Debug" : "Release"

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
