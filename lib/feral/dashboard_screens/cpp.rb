require_relative "../cmake_inventory"
require_relative "../cmake_interrogation"

module Feral
  module DashboardScreens
    class Cpp < Base
      def render
        super
        @out.puts "Build directory: #{@context.build_dir}"
        @inventory = CMakeInventory.new(@project.root)
        @out.puts "CMake static inventory: #{@inventory.files.size} files, #{@inventory.dependencies.size} dependency mentions, #{@inventory.targets.size} target declarations"
        @inventory.dependencies.group_by(&:kind).each do |kind, entries|
          @out.puts "  #{kind}: #{entries.map(&:name).uniq.join(', ')}"
        end
        @inventory.errors.each { |error| @out.puts paint(error, :warning) }
        @out.puts(@evaluated ? "Evaluated snapshot: #{@evaluated.targets.size} targets (#{@evaluated.name})" : "Evaluated snapshot: not requested")
      end

      def actions(prompt)
        @prompt = prompt
        {"Inspect CMake build system" => -> { browse_cmake }}
      end

      private

      def browse_cmake
        inventory = @inventory || CMakeInventory.new(@project.root)
        groups = { "Dependencies" => inventory.dependencies, "Targets" => inventory.targets,
                   "Link declarations" => inventory.links, "All recognized commands" => inventory.entries }
        loop do
          choices = groups.keys + ["Interrogate CMake (configure)"]
          choices << "Evaluated targets" if @evaluated
          selected = @prompt.select("CMake inventory", choices + ["Back"])
          return if selected.nil? || selected == "Back"
          if selected == "Interrogate CMake (configure)"
            interrogate_cmake
            next
          elsif selected == "Evaluated targets"
            browse_evaluated
            next
          end
          groups.fetch(selected).each do |entry|
            suffix = entry.nested ? " [nested]" : ""
            @out.puts paint("#{entry.kind}: #{entry.name}#{suffix}", :title)
            @out.puts "  #{entry.arguments.join(' ')}" unless entry.arguments.empty?
            @out.puts "  Source: #{entry.source}"
          end
        end
      end

      def interrogate_cmake
        return unless @prompt.yes?("Run CMake in #{@context.build_dir}? Project code may execute and dependencies may download.", default: false)
        @evaluated = nil
        @out.puts "Configuring #{@context.configuration}..."
        @evaluated = CMakeInterrogation.new(@context).run
        @out.puts paint("Evaluated #{@evaluated.targets.size} targets", :good)
        browse_evaluated
      rescue Error, SystemCallError, CMake::AST::FileAPI::Error => error
        @out.puts paint(error.message, :error)
      end

      def browse_evaluated
        loop do
          choices = @evaluated.targets.map { |target| { name: "#{target.name} (#{target.type})", value: target.id } }
          choices << { name: "Back", value: :back }
          selected = @prompt.select("Evaluated targets / #{@evaluated.name}", choices, per_page: 12)
          return if selected.nil? || selected == :back
          target = @evaluated.target_by_id(selected)
          @out.puts paint("#{target.name} / #{target.type}", :title)
          @out.puts "Target dependencies:"
          target.dependency_ids.each do |id|
            dependency = @evaluated.targets.find { |candidate| candidate.id == id }
            @out.puts "  #{dependency ? dependency.name : id}"
          end
          @out.puts "Sources:"
          target.sources.each { |source| @out.puts "  #{source}" }
          @out.puts "Artifacts:"
          target.artifacts.each { |artifact| @out.puts "  #{artifact}" }
        end
      end


    end
  end
end
