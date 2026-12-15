# frozen_string_literal: true

require "cmake/ast"
require "dast"
require_relative "dependency"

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
      @dependencies = {}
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

    # Explicit catalog: consumers choose the dependency, not arbitrary CMake.
    def dependency(name)
      key = name.to_s
      raise ArgumentError, "duplicate dependency: #{key}" if @dependencies.key?(key)
      @dependencies[key] = {
        "manyfold" => Dependency.new(package: "Manyfold", minimum: "0.1.0",
                                     commands: %w[manyfold_add_library manyfold_embed manyfold_require_ozz],
                                     repo: "meleneth/manyfold", pin: "c1ead808f74c7180ff69e959b85bfe284a98d231",
                                     options: {MANYFOLD_BUILD_TESTS: "OFF"}, debian: "manyfold-dev"),
        "tracy" => Dependency.new(package: "Tracy", minimum: "0.13.1", target: "Tracy::TracyClient",
                                  repo: "wolfpld/tracy", pin: "v0.13.1", debian: "libtracy-dev",
                                  options: {TRACY_ENABLE: "ON", TRACY_ON_DEMAND: "ON"}),
        "ozz" => Dependency.new(package: "ozz", minimum: "0.16.0", target: "ozz_animation",
                                repo: "guillaumeblanc/ozz-animation", pin: "0.16.0", debian: "libozz-animation-dev",
                                options: %w[tools samples tests howtos fbx gltf data postfix].to_h { |opt| ["ozz_build_#{opt}", "OFF"] }),
        "sml" => Dependency.new(package: "sml", minimum: "1.1.11", target: "sml::sml",
                                repo: "boost-ext/sml", pin: "v1.1.11", headers: "include", debian: "libboost-sml-dev"),
        "catch2" => Dependency.new(package: "Catch2", minimum: "3.7.1", target: "Catch2::Catch2WithMain",
                                   repo: "catchorg/Catch2", pin: "v3.8.1", options: {CATCH_BUILD_TESTING: "OFF"},
                                   debian: "libcatch2-dev")
      }.fetch(key) { raise ArgumentError, "unknown dependency: #{key}" }
      self
    end

    def docker(install: [])
      @docker_packages = install.map(&:to_s)
    end

    def dockerfile
      packages = @docker_packages.map { |key| @dependencies.fetch(key).debian }
      base = @dependencies.key?("manyfold") ? "ruby:4.0.10-trixie" : "debian:trixie"
      DAST.build do
        from base do
          apt_install %w[ca-certificates git cmake ninja-build g++] + packages
          workdir "/workspace"
          append_copy ".", "."
          append_run "cmake -S . -B build -G Ninja && cmake --build build && ctest --test-dir build --output-on-failure"
        end
      end.to_source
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
      unless @dependencies.empty?
        doc.append_command(:include, "FetchContent")
        doc.append_command(:set, "FERAL_DEPENDENCIES", "AUTO", "CACHE", "STRING", "Acquisition")
        doc.append_block(<<~CMAKE)
          if(NOT FERAL_DEPENDENCIES MATCHES "^(AUTO|SYSTEM|SOURCE)$")
            message(FATAL_ERROR "Expected AUTO, SYSTEM or SOURCE")
          endif()
        CMAKE
        doc.append_command(:set, "MANYFOLD_DEPENDENCIES", '"${FERAL_DEPENDENCIES}"') if @dependencies.key?("manyfold")
        @dependencies.each { |name, recipe| recipe.emit(doc, name) }
      end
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
      files = @sources.merge("CMakeLists.txt" => doc.to_source.freeze)
      files["Dockerfile"] = dockerfile if @docker_packages
      files.freeze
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
      @targets[key] = {kind: kind, sources: sources.map(&:dup), links: links.map { |link| link_name(link) }}
      self
    end

    def link_name(link)
      value = link.to_s
      return value if value.match?(/\A[A-Za-z][A-Za-z0-9_]*::[A-Za-z][A-Za-z0-9_]*\z/)
      identifier(value)
    end

    def validate!
      external = @dependencies.values.map(&:target)
      raise ArgumentError, "no targets declared" if @targets.empty?
      @targets.each do |name, target|
        target[:sources].each { |path| raise ArgumentError, "#{name}: missing source #{path}" unless @sources.key?(path) }
        target[:links].each do |link|
          raise ArgumentError, "#{name}: expected library #{link}" unless @targets.dig(link, :kind) == :library || external.include?(link)
        end
      end
      visiting = {}
      visit = lambda do |name|
        raise ArgumentError, "cyclic target dependency: #{name}" if visiting[name] == :active
        return if visiting[name] == :done
        visiting[name] = :active
        @targets.fetch(name)[:links].each { |link| visit.call(link) if @targets.key?(link) }
        visiting[name] = :done
      end
      @targets.each_key { |name| visit.call(name) }
      @tests.each_value do |name|
        raise ArgumentError, "test requires executable: #{name}" unless @targets.dig(name, :kind) == :executable
      end
    end
  end
end
