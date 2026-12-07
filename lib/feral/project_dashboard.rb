require_relative "dashboard_screens"

module Feral
  # Static by default; CMake evaluation requires an explicit action.
  class ProjectDashboard
    COLORS = { title: "5fcde4", good: "99e550", warning: "fbf236",
               error: "ac3232", muted: "9badb7", text: "cbdbfc" }.freeze

    def initialize(context, out:, input: $stdin, prompt: nil)
      @context, @out, @input = context, out, input
      @project = context.project
      @prompt = prompt
      reset_screen
    end

    def run
      if !@prompt && @input.tty? && @out.tty? && ENV['TERM'] != 'dumb'
        require_relative 'dashboard_workspace'
        return DashboardWorkspace.new(@context, input: @input, out: @out, capabilities: ->(project) { capabilities(project) }).run
      end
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
        actions = @screen.actions(@prompt)
        actions.each_key { |name| choices.insert(1, { name: name, value: name }) }
        choices.insert(1, { name: "Switch configuration", value: :configuration }) if @project.configurations.size > 1
        selected = @prompt.select("Project dashboard", choices)
        case selected
        when :modules then browse_modules
        when :configuration then switch_configuration
        when :refresh
          project = Project.new(@project.path)
          @context = Invocation.new(project: project, configuration: project.active, command: "status")
          @project = project
          reset_screen
        when :quit, nil then return 0
        else actions.fetch(selected).call
        end
        render
      end
    rescue Interrupt
      0
    end

    def render
      @out.puts paint("FERAL / #{@project.name}", :title)
      @out.puts "Language: #{@project.language}  |  Manifest schema: #{@project.metadata.fetch("schema")}"
      @out.puts "Root: #{@project.root}"
      @out.puts "Context: #{@context.platform}/#{@context.configuration}"
      @out.puts "Git: #{git_state}"
      %w[Dockerfile .gitlab-ci.yml].each { |path| show_file(path, optional: true) }
      @screen.render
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

    def capabilities(project = @project)
      inspector = ModuleInspection.new(project)
      Modules.all.select { |entry| entry.languages.include?(project.language) }.map do |entry|
        inspector.inspect(entry)
      rescue Error, SystemCallError, CMake::AST::ParseError, CMake::AST::EditError => error
        ModuleInspection::Result.new(name: entry.name, state: "unverified", details: [error.message])
      end
    end

    private

    def reset_screen
      @screen = DashboardScreens.fetch(@project.language).new(@context, out: @out, paint: method(:paint))
    end

    def switch_configuration
      selected = @prompt.select("Select configuration", @project.configurations + ["Back"])
      return if selected.nil? || selected == "Back"
      GitRepository.new(@project.root).assert_clean!
      @project.activate(selected)
      @context = Invocation.new(project: @project, configuration: selected, command: "status")
      reset_screen
    rescue Error, SystemCallError => error
      @out.puts paint(error.message, :error)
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
