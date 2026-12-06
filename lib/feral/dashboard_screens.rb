require_relative "native_inventory"
require_relative "native_interrogation"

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

    class Native < Base
      def render
        super
        @inventory = inspector.new(@project.root).read
        @out.puts "Static dependency inventory:"
        @inventory.each { |group, items| @out.puts "  #{group}: #{items.size} entries" }
        @out.puts(@evaluated ? "Installed snapshot: #{@evaluated.size} entries" : "Installed snapshot: not requested")
      rescue Error, SystemCallError => error
        @inventory = {}
        @out.puts paint(error.message, :warning)
      end

      def actions(prompt)
        choices = {
          "Inspect declared dependencies" => -> { show_inventory },
          "Interrogate installed dependencies" => -> { interrogate(prompt) }
        }
        choices["View installed snapshot"] = -> { show_evaluated } if @evaluated
        choices
      end

      private

      def show_inventory
        (@inventory || {}).each do |group, items|
          @out.puts paint(group, :title)
          items.each { |item| @out.puts "  #{item}" }
        end
      end

      def interrogate(prompt)
        argv = NativeInterrogation.command(@project.language)
        return unless prompt.yes?("Run #{argv.shelljoin} in this project? Trust project configuration before proceeding.", default: false)
        @evaluated = nil
        @evaluated = NativeInterrogation.run(@project)
        show_evaluated
      rescue Error, SystemCallError => error
        @out.puts paint(error.message, :error)
      end

      def show_evaluated
        @out.puts paint("Installed dependency snapshot", :title)
        @evaluated.each { |line| @out.puts line }
      end
    end

    class Ruby < Native
      def inspector = NativeInventory::Ruby

      def render
        super
        show_file("app.rb")
        show_file(".rubocop.yml")
      end
    end

    class Python < Native
      def inspector = NativeInventory::Python

      def render
        super
        @out.puts "Virtual environment: #{File.directory?(File.join(@project.root, '.venv')) ? 'present' : 'not present'}"
        @out.puts "Distribution directory: #{File.directory?(File.join(@project.root, 'dist')) ? 'present' : 'not present'}"
      end
    end

    class Vue < Native
      def inspector = NativeInventory::Vue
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
