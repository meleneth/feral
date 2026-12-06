module Feral
  module DashboardScreens
    class Base
      def initialize(context, out:, paint:)
        @context, @project, @out, @paint = context, context.project, out, paint
      end

      def render
        @out.puts "Declared dependency layout:"
        @project.dependency_layout.each { |key, value| @out.puts "  #{key}: #{Array(value).join(', ')}" }
        @out.puts "Declared build layout:"
        @project.build_layout.each { |key, value| @out.puts "  #{key}: #{Array(value).join(', ')}" }
        %w[manifest lockfile].each do |key|
          path = @project.dependency_layout[key]
          show_file(path) if path
        end
      end

      def actions(_prompt) = {}

      private

      def paint(value, role) = @paint.call(value, role)

      def show_file(path)
        exists = File.file?(File.join(@project.root, path))
        @out.puts "#{path}: #{paint(exists ? 'present' : 'not present', exists ? :good : :warning)}"
      end
    end

    class Ruby < Base
      def render
        super
        show_file("app.rb")
        show_file(".rubocop.yml")
        Dir.glob(File.join(@project.root, "*.gemspec")).sort.each { |path| show_file(File.basename(path)) }
      end
    end

    class Python < Base
      def render
        super
        @out.puts "Virtual environment: #{File.directory?(File.join(@project.root, '.venv')) ? 'present' : 'not present'}"
        @out.puts "Distribution directory: #{File.directory?(File.join(@project.root, 'dist')) ? 'present' : 'not present'}"
      end
    end

    class Vue < Base
      def render
        super
        path = File.join(@project.root, "package.json")
        return unless File.file?(path)
        data = JSON.parse(File.binread(path))
        raise Error, "expected package.json object" unless data.is_a?(Hash)
        %w[dependencies devDependencies peerDependencies scripts].each do |key|
          values = data.fetch(key, {})
          next unless values.is_a?(Hash)
          @out.puts "#{key}:"
          values.sort.each { |name, value| @out.puts "  #{name}: #{value}" }
        end
      rescue JSON::ParserError, SystemCallError, Error => error
        @out.puts paint("Cannot inspect package.json: #{error.message}", :warning)
      end
    end
  end
end

require_relative "dashboard_screens/cpp"

module Feral
  module DashboardScreens
    REGISTRY = {"cpp"=>Cpp, "ruby"=>Ruby, "python"=>Python, "vue"=>Vue}.freeze
    def self.fetch(language) = REGISTRY.fetch(language)
  end
end
