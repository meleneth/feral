require "open3"
require "bundler"

module Feral
  module NativeInterrogation
    COMMANDS = {
      "ruby"=>%w[bundle list],
      "python"=>%w[uv pip list --python .venv/bin/python --format json],
      "vue"=>%w[pnpm list --depth Infinity --json]
    }.freeze

    def self.command(language) = COMMANDS.fetch(language).dup

    def self.run(project, runner: nil)
      runner ||= lambda do |*argv|
        Bundler.with_unbundled_env { Open3.capture3(*argv, chdir: project.root) }
      end
      stdout, stderr, status = runner.call(*command(project.language))
      raise Error, "Dependency interrogation failed: #{stderr.strip}" unless status.success?
      case project.language
      when "ruby"
        stdout.lines.map(&:strip).reject(&:empty?)
      when "python"
        data = JSON.parse(stdout)
        raise Error, "expected Python package list" unless data.is_a?(Array)
        data.map { |item| "#{item.fetch('name')} #{item.fetch('version')}" }
      when "vue"
        data = JSON.parse(stdout)
        raise Error, "expected pnpm project list" unless data.is_a?(Array)
        data.flat_map do |item|
          lines = ["Project: #{item['name']}"]
          %w[dependencies devDependencies optionalDependencies].each do |group|
            flatten(item.fetch(group, {}), lines, 0, group)
          end
          lines
        end
      end
    rescue JSON::ParserError, KeyError, TypeError => error
      raise Error, "Invalid native tool reply: #{error.message}"
    end

    def self.flatten(dependencies, lines, depth, group)
      dependencies.sort.each do |name, item|
        lines << "#{'  ' * depth}#{group}: #{name} #{item['version']}"
        flatten(item.fetch("dependencies", {}), lines, depth + 1, "dependency")
      end
    end
    private_class_method :flatten
  end
end
