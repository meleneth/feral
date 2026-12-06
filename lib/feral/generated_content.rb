module Feral
  module GeneratedContent
    def codegen(name, target: nil)
      validate_name(name)
      target ||= @project.name
      validate_name(target)
      edit("codegen:#{name}:#{target}", "Add #{name} Ruby generation pipeline", "Edit `content/#{name}.rb`; `tools/generate_#{name}.rb` generates a build-directory header for `#{target}`.") do |document|
        document.target(target).declaration
        source = "content/#{name}.rb"
        script = "tools/generate_#{name}.rb"
        output = cmake_variable("CMAKE_CURRENT_BINARY_DIR") + "/generated/#{name}.hpp"
        source_path = cmake_variable("CMAKE_CURRENT_SOURCE_DIR")
        ruby = cmake_variable("FERAL_HOST_RUBY")
        generator = "#{name}_generate"
        commands = [
          "add_custom_command(OUTPUT \"#{output}\" COMMAND \"#{ruby}\" \"#{source_path}/#{script}\" \"#{source_path}/#{source}\" \"#{output}\" DEPENDS \"#{source_path}/#{script}\" \"#{source_path}/#{source}\" VERBATIM)",
          "add_custom_target(#{generator} DEPENDS \"#{output}\")",
          "add_dependencies(#{target} #{generator})",
          "target_include_directories(#{target} PRIVATE \"#{cmake_variable("CMAKE_CURRENT_BINARY_DIR")}/generated\")"
        ]
        ensure_statement(document, "find_program(FERAL_HOST_RUBY NAMES ruby REQUIRED NO_CMAKE_FIND_ROOT_PATH)", key: ["find_program", "FERAL_HOST_RUBY"])
        ensure_statement(document, commands[0], key: ["add_custom_command", "OUTPUT", "\"#{output}\""])
        ensure_statement(document, commands[1], key: ["add_custom_target", generator])
        ensure_statement(document, commands[2], key: ["add_dependencies", target, generator])
        ensure_exact_statement(document, commands[3])
        scaffold(source, "entry :example, 1\n")
        scaffold(script, generator_source(name))
      end
    end

    def assets(name, target: nil)
      validate_name(name)
      raise Error, "asset name must be lowercase" unless /\A[a-z][a-z0-9_]*\z/.match?(name)
      target ||= @project.name
      validate_name(target)
      CMake::AST.parse_file(@path).target(target).declaration
      install_recipe("manyfold")
      edit("assets:#{name}:#{target}", "Add #{name} asset pipeline", "Manyfold cooks `assets/#{name}/` and embeds the bundle in `#{target}`. Native Linux/Android only.") do |document|
        document.target(target).declaration
        library = "#{name}_assets"
        root = "assets/#{name}"
        bundle = "#{name}_bundle"
        ensure_statement(document, "manyfold_add_library(TARGET #{library} SOURCE_DIR #{root})", key: ["manyfold_add_library", "TARGET", library])
        document.target(target).links.add(CMake::AST::Argument.word(library))
        ensure_statement(document, "get_target_property(#{bundle} #{library} MANYFOLD_BUNDLE)", key: ["get_target_property", bundle])
        ensure_statement(document, "manyfold_embed(TARGET #{target} INPUT \"#{cmake_variable(bundle)}\" NAME #{name}_bytes PRODUCER #{library}_cook)", key: ["manyfold_embed", "TARGET", target, "INPUT", "\"#{cmake_variable(bundle)}\""])
        scaffold("#{root}/triangle/asset.rb", "asset :mesh, :triangle, source: \"triangle.obj\"\n")
        scaffold("#{root}/triangle/triangle.obj", "v 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 0 1\nf 1/1 2/2 3/3\n")
      end
    end

    private

    def cmake_variable(name) = '$' + "{#{name}}"

    def ensure_statement(document, source, key:)
      desired = CMake::AST.parse(source).commands.fetch(0)
      matches = document.commands(key.first).select do |command|
        command.arguments.map(&:raw).take(key.length - 1) == key.drop(1)
      end
      if matches.empty?
        document.append_command(desired.name, *desired.arguments.map(&:raw))
      elsif matches.length != 1 || !document.nodes.include?(matches.first) ||
            matches.first.arguments.map(&:raw) != desired.arguments.map(&:raw)
        raise Error, "conflicting generated statement: #{key.join(' ')}"
      end
    end

    def ensure_exact_statement(document, source)
      desired = CMake::AST.parse(source).commands.fetch(0)
      matches = document.commands(desired.name).select { |c| c.arguments.map(&:raw) == desired.arguments.map(&:raw) }
      return if matches.length == 1 && document.nodes.include?(matches.first)
      raise Error, "ambiguous generated statement" unless matches.empty?
      document.append_command(desired.name, *desired.arguments.map(&:raw))
    end

    def scaffold(relative, content)
      path = File.join(@project.root, relative)
      # Existing authored content is intentionally never overwritten.
      if File.exist?(path) || File.symlink?(path)
        raise Error, "not a regular scaffold file: #{relative}" unless File.file?(path) && !File.symlink?(path)
        return
      end
      FileUtils.mkdir_p(File.dirname(path))
      File.open(path, "wx") do |file|
        @changes[path] = [nil, content]
        file.write(content)
      end
    end

    def generator_source(name)
      <<~RUBY
        require "fileutils"
        require "tempfile"

        class Catalog
          attr_reader :entries
          def initialize
            @entries = {}
          end

          def entry(name, value)
            key = name.to_s
            raise ArgumentError, "invalid identifier" unless /\\A[a-z][a-z0-9_]*\\z/.match?(key)
            raise ArgumentError, "duplicate entry" if entries.key?(key)
            raise ArgumentError, "expected signed 32-bit integer" unless value.is_a?(Integer) && (-2147483648..2147483647).cover?(value)
            entries[key] = value
          end
        end

        abort "usage: generator INPUT OUTPUT" unless ARGV.length == 2
        input, output = ARGV
        catalog = Catalog.new
        catalog.instance_eval(File.read(input), input, 1)
        lines = ["#pragma once", "namespace generated::#{name} {"]
        catalog.entries.sort.each do |key, value|
          lines << "inline constexpr int \#{key} = \#{value};"
        end
        lines << "}"
        bytes = lines.join("\\n") + "\\n"
        # Avoid touching unchanged output; keep replacement atomic.
        unless File.file?(output) && File.binread(output) == bytes
          FileUtils.mkdir_p(File.dirname(output))
          Tempfile.create("generated", File.dirname(output)) do |file|
            file.write(bytes)
            file.flush
            File.rename(file.path, output)
          end
        end
      RUBY
    end
  end
end
