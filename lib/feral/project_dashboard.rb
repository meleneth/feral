require_relative "cmake_inventory"
require_relative "cmake_interrogation"

module Feral
  # Static by default; CMake evaluation requires an explicit action.
  class ProjectDashboard
    MANIFESTS = {
      "cpp" => %w[CMakeLists.txt], "ruby" => %w[Gemfile],
      "python" => %w[pyproject.toml], "vue" => %w[package.json]
    }.freeze
    COLORS = { title: "5fcde4", good: "99e550", warning: "fbf236",
               error: "ac3232", muted: "9badb7", text: "cbdbfc" }.freeze

    def initialize(context, out:, input: $stdin, prompt: nil)
      @context, @out, @input = context, out, input
      @project = context.project
      @prompt = prompt
    end

    def run
      render
      return 0 unless @prompt || (@input.tty? && @out.tty?)
      unless @prompt
        require "tty-prompt"
        @prompt = TTY::Prompt.new(input: @input, output: @out)
      end
      loop do
        choices = [
          { name: "Inspect capabilities", value: :modules },
          { name: "Refresh project", value: :refresh },
          { name: "Quit", value: :quit }
        ]
        choices.insert(1, { name: "Inspect CMake build system", value: :cmake }) if @project.language == "cpp"
        case @prompt.select("Project dashboard", choices)
        when :modules then browse_modules
        when :cmake then browse_cmake
        when :refresh
          @evaluated = nil
          project = Project.new(@project.path)
          @context = Invocation.new(project: project, configuration: project.active, command: "status")
          @project = project
        when :quit, nil then return 0
        end
        render
      end
    rescue Interrupt
      0
    end

    def render
      @out.puts paint("FERAL / #{@project.name}", :title)
      @out.puts "Language: #{@project.language}  |  Manifest schema: 1"
      @out.puts "Root: #{@project.root}"
      @out.puts "Context: #{@context.platform}/#{@context.configuration}"
      @out.puts "Build directory: #{@context.build_dir}" if @project.language == "cpp"
      @out.puts "Git: #{git_state}"
      MANIFESTS.fetch(@project.language).each { |path| show_file(path) }
      %w[Dockerfile .gitlab-ci.yml].each { |path| show_file(path, optional: true) }
      if @project.language == "cpp"
        @inventory = CMakeInventory.new(@project.root)
        @out.puts "CMake static inventory: #{@inventory.files.size} files, #{@inventory.dependencies.size} dependency mentions, #{@inventory.targets.size} target declarations"
        @inventory.dependencies.group_by(&:kind).each do |kind, entries|
          @out.puts "  #{kind}: #{entries.map(&:name).uniq.join(', ')}"
        end
        @inventory.errors.each { |error| @out.puts paint(error, :warning) }
        @out.puts(@evaluated ? "Evaluated snapshot: #{@evaluated.targets.size} targets (#{@evaluated.name})" : "Evaluated snapshot: not requested")
      end
      results = capabilities
      if results.empty?
        @out.puts "No registered capabilities for this language"
      else
        @out.puts "Capabilities (primary target):"
        results.group_by(&:state).sort.each do |state, entries|
          @out.puts "  #{paint(state, state_color(state))} (#{entries.size}): #{entries.map(&:name).join(', ')}"
        end
      end
    end

    def capabilities
      inspector = ModuleInspection.new(@project)
      Modules.all.select { |entry| entry.languages.include?(@project.language) }.map do |entry|
        inspector.inspect(entry)
      rescue Error, SystemCallError, CMake::AST::ParseError, CMake::AST::EditError => error
        ModuleInspection::Result.new(name: entry.name, state: "unverified", details: [error.message])
      end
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

    def browse_modules
      results = capabilities
      return if results.empty?
      loop do
        choices = results.map { |r| { name: "#{r.name} [#{r.state}]", value: r.name } }
        choices << { name: "Back", value: :back }
        selected = @prompt.select("Capabilities", choices, per_page: 12)
        return if selected.nil? || selected == :back
        result = results.find { |r| r.name == selected }
        @out.puts paint("#{result.name}: #{result.state}", state_color(result.state))
        @out.puts result.details.join("\n")
        @out.puts Modules.fetch(result.name).info
      end
    end

    def show_file(path, optional: false)
      exists = File.file?(File.join(@project.root, path))
      state = exists ? "present" : (optional ? "not present" : "missing")
      @out.puts "#{path}: #{paint(state, exists ? :good : (optional ? :muted : :error))}"
    end

    def git_state
      repository = GitRepository.new(@project.root)
      branch, status = git("rev-parse", "--abbrev-ref", "HEAD")
      return paint("unavailable", :warning) unless status.success?
      repository.assert_clean!
      "#{branch.strip} / #{paint('clean', :good)}"
    rescue Error => error
      "#{branch&.strip} / #{paint(error.message, :warning)}"
    end

    def git(*args)
      env = %w[GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES].to_h { |key| [key, nil] }
      output, _, status = Open3.capture3(env, "git", "-C", @project.root, *args)
      [output, status]
    end

    def state_color(state)
      case state
      when "installed" then :good
      when "available" then :muted
      when "conflicting", "incomplete" then :error
      else :warning
      end
    end

    def paint(value, role)
      # DB32, a Lospec palette in the Lospec500 collection.
      return value unless @out.tty? && !ENV.key?("NO_COLOR") && ENV["TERM"] != "dumb"
      rgb = COLORS.fetch(role).scan(/../).map { |part| part.to_i(16) }
      "\e[38;2;#{rgb.join(';')}m#{value}\e[0m"
    end
  end
end
