require "io/console"
require "stringio"
require_relative "dashboard_tree"
require_relative "dashboard_pages"
require_relative "dashboard_theme"
require_relative "dashboard_frame"
require_relative "dashboard_console"
require_relative "dashboard_job"

module Feral
  class DashboardWorkspace
    Entry = Struct.new(:label, :info, :bespoke, keyword_init: true)
    PANES = %w[Select Information Details].freeze

    class Navigation
      attr_reader :focus, :selection, :offsets
      def initialize
        @focus = @selection = 0
        @offsets = [0, 0, 0]
      end
      def select(index, height)
        @selection = index
        @offsets[1] = @offsets[2] = 0
        @offsets[0] = [@offsets[0], index].min
        @offsets[0] = [@offsets[0], index - height + 1].max
      end
      def reflow(lengths, heights)
        @selection = @selection.clamp(0, [lengths[0] - 1, 0].max)
        @offsets[0] = [@offsets[0], @selection].min
        @offsets[0] = [@offsets[0], @selection - heights[0] + 1].max
        @offsets.each_index do |index|
          @offsets[index] = @offsets[index].clamp(0, [lengths[index] - heights[index], 0].max)
        end
      end
      def tab(reverse: false)
        @focus = (@focus + (reverse ? -1 : 1)) % 3
      end
      def move(delta, lengths, heights)
        if focus.zero?
          previous = @selection
          @selection = (@selection + delta).clamp(0, [lengths[0] - 1, 0].max)
          @offsets[1] = @offsets[2] = 0 if previous != @selection
          @offsets[0] = [@offsets[0], @selection].min
          @offsets[0] = [@offsets[0], @selection - heights[0] + 1].max
        else
          @offsets[focus] = (@offsets[focus] + delta).clamp(0, [lengths[focus] - heights[focus], 0].max)
        end
      end
    end

    def initialize(context, input:, out:, capabilities:)
      @context, @project, @input, @out = context, context.project, input, out
      @capabilities = capabilities
      @console = DashboardConsole.new
      @job = DashboardJob.new
      @nav = Navigation.new
      refresh
    end

    def run
      @out.print "\e[?1049h\e[?25l"
      @input.raw do
        loop do
          draw
          key = read_key
          break if key.nil?
          if key == "\u0003"
            if @job.running?
              @job.cancel
              @console.append("Interrupt requested")
              next
            end
            break
          end
          next if [:resize, :job].include?(key)
          if @console.open?
            console_key(key)
            next
          end
          case key
          when "q"
            if @job.running?
              @notice = "Command running; Ctrl-C cancels before exit"
            else
              break
            end
          when "\t" then @nav.tab
          when "\e[Z" then @nav.tab(reverse: true)
          when "\e[A", "k" then move(-1)
          when "\e[B", "j" then move(1)
          when "\e[5~" then move(-@heights[@nav.focus])
          when "\e[6~" then move(@heights[@nav.focus])
          when "\e[C", "l" then open_node if @nav.focus.zero?
          when "\e[D", "h" then close_node if @nav.focus.zero?
          when "\r", "\n" then toggle_node if @nav.focus.zero?
          when "1", "2", "3", "4", "5" then switch_page(key.to_i - 1)
          when "`", "~" then @console.toggle
          when "/" then search_targets if @page_index == 1
          when "r" then reload_project unless busy?
          when "c" then interrogate if @project.language == "cpp" && !busy?
          end
          break if @quit && !@job.running?
          @quit = false if @quit
        end
      end
      0
    ensure
      @job.close
      @out.print "\e[0m\e[?25h\e[?1049l"
      @out.flush
    end

    private

    def busy?
      return false unless @job.running?
      @notice = "Command running; Ctrl-C cancels"
      true
    end

    def reload_project
      return if busy?
      project = Project.new(@project.path)
      @context = Invocation.new(project: project, configuration: project.active, command: "status")
      @project = project
      refresh
    rescue Error, SystemCallError => error
      @notice = error.message
    end

    def refresh
      @nav = Navigation.new
      @evaluated = nil
      @evaluation_error = nil
      @evaluation_index = nil
      @notice = nil
      @git_status = git_summary.first
      @tree = DashboardTree.new
      @pages = nil
      node = DashboardTree::Node
      overview = ["Project: #{@project.name}", "Language: #{@project.language}",
        "Root: #{@project.root}", "Configuration: #{@context.configuration}",
        "Manifest schema: #{@project.metadata['schema']}", @git_status]
      %w[Dockerfile .gitlab-ci.yml].each do |file|
        overview << "#{file}: #{File.file?(File.join(@project.root, file)) ? 'present' : 'not present'}"
      end
      summary = []
      add("Overview", overview, summary)
      profiles = @project.configurations.map do |profile|
        invocation = Invocation.new(project: @project, configuration: profile, command: "status")
        details = ["Platform: #{invocation.platform}", "Build directory: #{invocation.build_dir}"]
        if @project.language == "cpp"
          details << "CMake configuration: #{invocation.cmake_config}"
          begin
            details.concat(invocation.configure_options)
          rescue Error => error
            details << error.message
          end
        end
        details << "Build directory exists: #{File.directory?(invocation.build_dir) ? 'yes' : 'no'}"
        node.new(label: "#{profile}#{profile == @context.configuration ? ' [active]' : ''}",
          info: ["Build configuration: #{profile}", "Enter to activate", *details], details: details, action: -> { activate(profile) })
      end
      @tree.roots << node.new(label: "Build profiles (#{profiles.size})", info: ["Select a profile and press Enter."], children: profiles)
      add("Build layout", @project.build_layout.map { |key, value| "#{key}: #{Array(value).join(', ')}" },
        @project.dependency_layout.map { |key, value| "#{key}: #{Array(value).join(', ')}" } +
        @project.metadata.fetch("runtime", {}).map { |key, value| "Runtime #{key}: #{value.inspect}" })
      begin
        if @project.language == "cpp"
          inventory = CMakeInventory.new(@project.root)
          summary << "CMake: #{inventory.files.size} files | #{inventory.targets.size} targets | #{inventory.dependencies.size} dependency declarations"
          summary << "Executables: #{inventory.targets.select { |entry| entry.kind == :executable }.map(&:name).uniq.join(', ')}"
          summary << "Libraries: #{inventory.targets.select { |entry| entry.kind == :library }.map(&:name).uniq.join(', ')}"
          summary.concat(inventory.errors)
          @tree.roots.concat(DashboardTree.cmake(inventory))
          @evaluation_index = @tree.roots.length
          @tree.roots << evaluation_node
        else
          inspector = DashboardScreens.fetch(@project.language).new(@context, out: StringIO.new, paint: ->(v, _) { v }).inspector
          inspector.new(@project.root).read.each do |group, items|
            summary << "#{group}: #{items.size} entries"
            @tree.roots << node.new(label: "#{group} (#{items.size})", details: items.map(&:to_s),
              children: items.map { |item| node.new(label: item.to_s, info: [group.to_s, item.to_s]) })
          end
          @tree.roots << node.new(label: "Interrogate installed dependencies", info: ["Enter to inspect installed packages"], action: -> { interrogate_native })
        end
      rescue Error, SystemCallError, CMake::AST::ParseError, CMake::AST::EditError => error
        add("Native inspection error", [error.message], [])
      end
      begin
        results = @capabilities.call(@project)
        groups = results.group_by(&:state).sort
        summary << "Capabilities: #{groups.map { |state, items| "#{items.size} #{state}" }.join(' | ')}"
        @tree.roots << node.new(label: "Capabilities (#{results.size})",
          info: groups.map { |state, items| "#{state}: #{items.size}" },
          details: results.map { |result| "#{result.name}: #{result.state}" },
          children: results.map { |result| node.new(label: "#{result.name} [#{result.state}]", info: [result.state, *result.details], details: Modules.fetch(result.name).info.lines.map(&:chomp)) })
      rescue Error, SystemCallError, CMake::AST::ParseError, CMake::AST::EditError => error
        add("Capability inspection error", [error.message], [])
      end
      summary << ""
      summary << "Navigate: Up/Down selects, Right or Enter expands, Left returns."
      summary << "Tab switches panes. Enter activates items marked *."
      summary << "CMake configuration: press c or select Evaluated targets." if @project.language == "cpp"
      @tree.roots << node.new(label: "Refresh project", action: -> { reload_project })
      @tree.roots << node.new(label: "Quit", action: -> { @quit = true })
      @pages = DashboardPages.partition(@tree.roots, evaluation_index: @evaluation_index, navigation: Navigation, navigate: method(:switch_page))
      @evaluation_index = @pages[1].evaluation_index
      switch_page(0)
    end

    def switch_page(index)
      return unless @pages && @pages[index]
      @page_index = index
      @page = @pages[index]
      @tree, @nav = @page.tree, @page.navigation
    end

    def console_key(key)
      command = @console.handle(key)
      return unless command
      return @console.append("Another command is running; Ctrl-C cancels it.") if @job.running?
      args = Shellwords.split(command)
      allowed = %w[status configure build test check lint]
      unless (args.length == 1 && allowed.include?(args.first)) ||
             (args.length == 2 && args.first == "explain" && %w[build run test configure].include?(args.last))
        @console.append("Unsupported command. Try status, explain build, configure, build, test, check, lint.")
        return
      end
      if %w[configure build test check lint].include?(args.first)
        @console.append("May execute project code. Confirm [y/N].")
        draw
        return @console.append("Cancelled") unless %w[y Y].include?(read_key)
      end
      # Capture native stdout/stderr without shell evaluation. Run the same
      # packaged entrypoint as the CLI under the current Ruby environment.
      executable = File.expand_path("../../exe/feral", __dir__)
      argv = [RbConfig.ruby, executable, *args, "--project", @project.path, "--configuration", @context.configuration]
      @job.start(argv, cwd: @project.root)
      @console.append("Running #{args.shelljoin} ...")
      @notice = "Running #{args.shelljoin}"
    rescue ArgumentError, Error, SystemCallError => error
      @console.append(error.message)
    end

    def search_targets
      clear_screen
      @out.print "Search target names (empty cancels): "
      @out.flush
      query = @input.cooked { @input.gets }.to_s.strip
      return if query.empty?
      roots = @tree.roots.select { |root| ["Targets", "Evaluated targets"].include?(root.label) && root.branch? }
      matches = roots.flat_map do |root|
        root.children.select { |target| target.label.downcase.include?(query.downcase) }.map do |target|
          DashboardTree::Node.new(label: "#{target.label} [#{root.label}]", info: target.info, details: target.details, topology: target.topology,
            children: target.branch? ? -> { target.children } : nil)
        end
      end
      result = DashboardTree::Node.new(label: "Search: #{query} (#{matches.size})", info: ["Matching declared and evaluated target names"], children: matches)
      @tree.roots << result
      index = @tree.visible.size - 1
      @nav.select(index, @heights[0])
      @tree.expand(@tree.visible.fetch(index))
    end

    def git_summary
      branch, status = Open3.capture2e("git", "-C", @project.root, "rev-parse", "--abbrev-ref", "HEAD")
      return ["Git: unavailable"] unless status.success?
      changes, status = Open3.capture2e("git", "-C", @project.root, "status", "--porcelain")
      ["Git: #{branch.strip} / #{status.success? ? (changes.empty? ? 'clean' : 'modified') : 'unknown'}"]
    rescue SystemCallError
      ["Git: unavailable"]
    end

    def activate(profile)
      return if busy?
      GitRepository.new(@project.root).assert_clean!
      @project.activate(profile)
      reload_project
    rescue Error, SystemCallError => error
      @notice = error.message
    end

    def interrogate_native
      return if busy?
      argv = NativeInterrogation.command(@project.language)
      clear_screen
      @out.print "Run #{argv.shelljoin}? [y/N] "
      @out.flush
      return unless %w[y Y].include?(read_key)
      items = NativeInterrogation.run(@project)
      switch_page(1)
      add("Installed snapshot", ["#{items.size} entries"], items)
      @nav.select(@tree.visible.size - 1, @heights[0])
    rescue Error, SystemCallError => error
      @notice = error.message
    end

    def evaluation_node
      return DashboardTree.evaluated(@evaluated) if @evaluated
      DashboardTree::Node.new(label: "Evaluated targets", info: ["No evaluated snapshot", "Press c to configure explicitly.", *@evaluation_error], details: ["CMake may execute project code and download dependencies."], action: -> { interrogate })
    end

    def interrogate
      return if busy?
      return unless @evaluation_index
      switch_page(1)
      clear_screen
      @out.puts "Configure #{@context.configuration} in #{@context.build_dir}?"
      @out.puts "CMake may execute project code and download dependencies."
      @out.print "Proceed? [y/N] "
      @out.flush
      return unless %w[y Y].include?(read_key)
      @evaluated = nil
      @evaluation_error = nil
      begin
        @out.print "\e[0m\e[?25h\e[?1049l"
        @out.flush
        @input.cooked do
          @evaluated = CMakeInterrogation.new(@context).run
        end
      rescue Error, SystemCallError, CMake::AST::FileAPI::Error => error
        @evaluation_error = error.message
      ensure
        @out.print "\e[?1049h\e[?25l"
        @tree.replace_root(@evaluation_index, evaluation_node)
        index = @tree.visible.index { |row| row.key == [@evaluation_index] }
        @nav.select(index, @heights[0])
        @tree.expand(@tree.visible.fetch(index)) if @evaluated
      end
    end

    def add(label, info, bespoke)
      @tree.roots << DashboardTree::Node.new(label: label, info: info, details: bespoke)
    end

    def lines(width: 60)
      visible = @tree.visible
      row = visible.fetch(@nav.selection)
      node = row.node
      [visible.map(&:label), ["Path: #{row.path.map(&:label).join(' / ')}", *node.info], @page ? @page.visualize(row, width: width) : node.details]
    end

    def open_node
      row = @tree.visible.fetch(@nav.selection)
      return unless row.node.branch?
      if @tree.expanded?(row)
        next_row = @tree.visible[@nav.selection + 1]
        @nav.select(@nav.selection + 1, @heights[0]) if next_row && next_row.depth > row.depth
      else
        @tree.expand(row)
      end
    end

    def close_node
      row = @tree.visible.fetch(@nav.selection)
      if @tree.expanded?(row)
        @tree.collapse(row)
      elsif row.depth.positive?
        index = @tree.visible.index { |candidate| candidate.key == row.key[0...-1] }
        @nav.select(index, @heights[0]) if index
      end
    end

    def toggle_node
      row = @tree.visible.fetch(@nav.selection)
      if row.node.action
        row.node.action.call
      elsif row.node.branch?
        @tree.expanded?(row) ? @tree.collapse(row) : @tree.expand(row)
      else
        @nav.tab
      end
    end

    def move(delta)
      @nav.move(delta, @lines.map(&:length), @heights)
    end

    def read_key
      size = @out.winsize
      loop do
        readers = [@input, @job.reader].compact
        ready = IO.select(readers, nil, nil, 0.1)&.first || []
        if @job.running?
          changed = false
          @job.poll do |line|
            @console.append(line)
            changed = true
          end
          unless @job.running?
            @notice = @job.success? ? "Command completed" : "Command failed"
            @git_status = git_summary.first
            changed = true
          end
          return :job if changed && !ready.include?(@input)
        end
        return :resize if @out.winsize != size
        break if ready.include?(@input)
      end
      key = @input.getch
      return key unless key == "\e"
      while IO.select([@input], nil, nil, 0.04)
        key += @input.getch
        break if key.match?(/\e\[[0-9;]*[A-Za-z~]\z/)
      end
      key
    rescue EOFError
      nil
    end

    def clean(value)
      value.to_s.gsub(/[[:cntrl:]]/, " ")
    end

    def fit(value, width)
      clean(value)[0, width].ljust(width)
    end

    def draw
      rows, cols = @out.winsize
      rows = 24 if rows.zero?
      cols = 80 if cols.zero?
      frame = DashboardFrame.new(rows, cols)
      unless frame.usable?
        @heights = [1, 1, 1]
        @lines = lines
      end
      if frame.usable?
        @heights = frame.heights
        @lines = frame.prepare(lines(width: frame.rects[2].w - 4))
        @nav.reflow(@lines.map(&:length), @heights)
        frame.compose(project: @project.name, configuration: @context.configuration,
          git: @git_status, pages: @pages.map(&:title), active_page: @page_index,
          visual_title: @page.visual_title, lines: @lines, navigation: @nav, notice: @notice)
        frame.overlay(@console) if @console.open?
      end
      @out.print DashboardTheme.pen if DashboardTheme.enabled?(@out)
      @out.print "\e[H"
      @out.print frame.render(out: @out)
      @out.flush
    end

    def clear_screen
      @out.print DashboardTheme.pen if DashboardTheme.enabled?(@out)
      @out.print "\e[H\e[2J"
    end

  end
end
