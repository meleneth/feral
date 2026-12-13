# frozen_string_literal: true

require "cmake/ast"

module Feral
  # Pure source generation. Consumers own filesystem and Git transactions.
  class CppProject
    def self.build(name, &block)
      new(name).tap { |project| project.instance_eval(&block) }.files
    end

    def initialize(name)
      @name = identifier(name)
      @sources = {}
      @targets = {}
      @tests = {}
    end

    def source(path, body)
      raise ArgumentError, "invalid source path" unless path.is_a?(String) &&
        path.match?(/\A[A-Za-z0-9_-]+(?:[\/.][A-Za-z0-9_-]+)*\z/) &&
        path != "CMakeLists.txt"
      raise ArgumentError, "duplicate source: #{path}" if @sources.key?(path)
      raise ArgumentError, "source must be a String" unless body.is_a?(String)
      @sources[path] = body.dup.freeze
      self
    end

    def executable(name, sources:, links: [])
      target(name, :executable, sources, links)
    end

    def library(name, sources:, links: [])
      target(name, :library, sources, links)
    end

    def test(name, target:)
      key = identifier(name)
      raise ArgumentError, "duplicate test: #{key}" if @tests.key?(key)
      @tests[key] = identifier(target)
      self
    end

    def files
      validate!
      doc = CMake::AST::Document.new
      doc.append_command(:cmake_minimum_required, "VERSION", "3.24")
      doc.append_command(:project, @name, "LANGUAGES", "CXX")
      doc.append_command(:set, "CMAKE_CXX_STANDARD", "20")
      doc.append_command(:set, "CMAKE_CXX_STANDARD_REQUIRED", "ON")
      doc.append_command(:set, "CMAKE_CXX_EXTENSIONS", "OFF")
      doc.append_command(:set, "CMAKE_EXPORT_COMPILE_COMMANDS", "ON")
      @targets.each do |name, target|
        if target[:kind] == :library
          doc.append_command(:add_library, name, "STATIC", *target[:sources])
        else
          doc.append_command(:add_executable, name, *target[:sources])
        end
      end
      @targets.each do |name, target|
        visibility = target[:kind] == :library ? "PUBLIC" : "PRIVATE"
        doc.append_command(:target_include_directories, name, visibility, "include")
        unless target[:links].empty?
          doc.append_command(:target_link_libraries, name, visibility, *target[:links])
        end
        doc.append_block("if(CMAKE_CXX_COMPILER_ID MATCHES \"GNU|Clang\")\n  target_compile_options(#{name} PRIVATE -Wall -Wextra -Wpedantic -Werror)\nendif()\n")
      end
      unless @tests.empty?
        doc.append_command(:enable_testing)
        @tests.each { |name, target| doc.append_command(:add_test, "NAME", name, "COMMAND", target) }
      end
      @sources.merge("CMakeLists.txt" => doc.to_source.freeze).freeze
    end

    private

    def identifier(name)
      value = name.to_s
      raise ArgumentError, "invalid target name: #{value}" unless value.match?(/\A[A-Za-z][A-Za-z0-9_-]*\z/)
      value
    end

    def target(name, kind, sources, links)
      key = identifier(name)
      raise ArgumentError, "duplicate target: #{key}" if @targets.key?(key)
      raise ArgumentError, "sources must be nonempty" unless sources.is_a?(Array) && !sources.empty? && sources.all? { |path| path.is_a?(String) } && sources.uniq == sources
      raise ArgumentError, "links must be an array" unless links.is_a?(Array)
      @targets[key] = {kind: kind, sources: sources.map(&:dup), links: links.map { |link| identifier(link) }}
      self
    end

    def validate!
      raise ArgumentError, "no targets declared" if @targets.empty?
      @targets.each do |name, target|
        target[:sources].each { |path| raise ArgumentError, "#{name}: missing source #{path}" unless @sources.key?(path) }
        target[:links].each do |link|
          raise ArgumentError, "#{name}: expected library #{link}" unless @targets.dig(link, :kind) == :library
        end
      end
      visiting = {}
      visit = lambda do |name|
        raise ArgumentError, "cyclic target dependency: #{name}" if visiting[name] == :active
        return if visiting[name] == :done
        visiting[name] = :active
        @targets.fetch(name)[:links].each { |link| visit.call(link) }
        visiting[name] = :done
      end
      @targets.each_key { |name| visit.call(name) }
      @tests.each_value do |name|
        raise ArgumentError, "test requires executable: #{name}" unless @targets.dig(name, :kind) == :executable
      end
    end
  end
end
