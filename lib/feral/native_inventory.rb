require "ripper"
require "tomlrb"

module Feral
  module NativeInventory
    class Ruby
      def initialize(root) = @root = root

      def read
        files = ["Gemfile"] + Dir.glob(File.join(@root, "*.gemspec")).sort.map { |p| File.basename(p) }
        files.select { |file| File.file?(File.join(@root, file)) }.to_h do |file|
          tree = Ripper.sexp(File.read(File.join(@root, file)))
          raise Error, "invalid Ruby syntax in #{file}" unless tree
          entries = []
          walk(tree, entries)
          [file, entries]
        end
      end

      private

      def walk(node, entries)
        return unless node.is_a?(Array)
        name, args = case node.first
                     when :command then [node[1][1], node[2]]
                     when :command_call then [node[3][1], node[4]]
                     when :method_add_arg
                       call = node[1]
                       token = call[0] == :fcall ? call[1] : (call[0] == :call ? call[3] : nil)
                       [token && token[1], node[2]]
                     end
        if %w[gem add_dependency add_runtime_dependency add_development_dependency gemspec].include?(name)
          args = args[1] if args && args[0] == :arg_paren
          values = args && args[0] == :args_add_block && args[1].is_a?(Array) ? args[1] : []
          entries << "#{name}: #{values.map { |value| literal(value) }.join(', ')}"
        end
        node.each { |child| walk(child, entries) if child.is_a?(Array) }
      end

      def literal(node)
        if node[0] == :string_literal && node[1]&.first == :string_content
          parts = node[1].drop(1)
          return parts.map { |part| part[1] }.join if parts.all? { |part| part[0] == :@tstring_content }
        end
        "<expression>"
      end
    end

    class Python
      def initialize(root) = @root = root

      def read
        data = Tomlrb.load_file(File.join(@root, "pyproject.toml"))
        project = data.fetch("project", {})
        result = {"project.dependencies"=>project.fetch("dependencies", []),
                  "build-system.requires"=>data.fetch("build-system", {}).fetch("requires", [])}
        project.fetch("optional-dependencies", {}).each { |name, items| result["optional: #{name}"] = items }
        data.fetch("dependency-groups", {}).each { |name, items| result["group: #{name}"] = items }
        result
      rescue Tomlrb::ParseError => error
        raise Error, "invalid pyproject.toml: #{error.message}"
      end
    end

    class Vue
      def initialize(root) = @root = root

      def read
        data = JSON.parse(File.read(File.join(@root, "package.json")))
        raise Error, "expected package.json object" unless data.is_a?(Hash)
        %w[dependencies devDependencies peerDependencies optionalDependencies scripts].to_h do |key|
          values = data.fetch(key, {})
          raise Error, "expected package.json object at #{key}" unless values.is_a?(Hash)
          [key, values.sort.map { |name, value| "#{name}: #{value}" }]
        end
      rescue JSON::ParserError => error
        raise Error, "invalid package.json: #{error.message}"
      end
    end
  end
end
