require "io/console"
require "stringio"
require_relative "dashboard_tree"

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
      @nav = Navigation.new
      refresh
    end

    def run
      @out.print "\e[?1049h\e[?25l"
      @input.raw do
        loop do
          draw
          key = read_key
          case key
          when "q", "\u0003", nil then break
          when "\t" then @nav.tab
          when "\e[Z" then @nav.tab(reverse: true)
          when "\e[A", "k" then move(-1)
          when "\e[B", "j" then move(1)
          when "\e[5~" then move(-@heights[@nav.focus])
          when "\e[6~" then move(@heights[@nav.focus])
          when "\e[C", "l" then open_node if @nav.focus.zero?
          when "\e[D", "h" then close_node if @nav.focus.zero?
          when "\r", "\n" then toggle_node if @nav.focus.zero?
          when "r" then refresh
          when "c" then interrogate if @project.language == "cpp"
          end
        end
      end
      0
    ensure
      @out.print "\e[0m\e[?25h\e[?1049l"
      @out.flush
    end

    private

    def refresh
      @nav = Navigation.new
      @evaluated = nil
      @evaluation_error = nil
      @entries = []
      @tree = DashboardTree.new
      add("Overview", ["Project: #{@project.name}", "Language: #{@project.language}",
        "Root: #{@project.root}", "Configuration: #{@context.configuration}",
        "Manifest schema: #{@project.metadata['schema']}"],
        @project.metadata.fetch("runtime", {}).map { |key, value| "#{key}: #{value.inspect}" })
      add("Build layout", @project.build_layout.map { |key, value| "#{key}: #{Array(value).join(', ')}" },
        @project.dependency_layout.map { |key, value| "#{key}: #{Array(value).join(', ')}" })
      if @project.language == "cpp"
        inventory = CMakeInventory.new(@project.root)
        DashboardTree.cmake(inventory).each { |node| @tree.roots << node }
        @evaluation_index = @tree.roots.length
        @tree.roots << evaluation_node
      else
        inspector = DashboardScreens.fetch(@project.language).new(@context, out: StringIO.new, paint: ->(v, _) { v }).inspector
        inspector.new(@project.root).read.each do |group, items|
          add(group.to_s, ["#{items.size} declared entries"], items.map(&:to_s))
        end
      end
      results = @capabilities.call
      add("Capabilities", results.group_by(&:state).map { |state, items| "#{state}: #{items.size}" },
        results.map { |result| "#{result.name}: #{result.state}" })
      results.each { |result| add("  #{result.name}", [result.state, *result.details], Modules.fetch(result.name).info.lines.map(&:chomp)) }
    rescue Error, SystemCallError, CMake::AST::ParseError => error
      add("Inspection error", [error.message], [])
    end

    def evaluation_node
      return DashboardTree.evaluated(@evaluated) if @evaluated
      DashboardTree::Node.new(label: "Evaluated targets", info: ["No evaluated snapshot", "Press c to configure explicitly.", *@evaluation_error], details: ["CMake may execute project code and download dependencies."])
    end

    def interrogate
      @out.print "\e[H\e[2J"
      @out.puts "Configure #{@context.configuration} in #{@context.build_dir}?"
      @out.puts "CMake may execute project code and download dependencies."
      @out.print "Proceed? [y/N] "
      @out.flush
      return unless %w[y Y].include?(read_key)
      @evaluated = nil
      @evaluation_error = nil
      begin
        @out.print "\e[?25h\e[?1049l"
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

    def lines
      visible = @tree.visible
      row = visible.fetch(@nav.selection)
      node = row.node
      [visible.map(&:label), ["Path: #{row.path.map(&:label).join(' / ')}", *node.info], node.details]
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
      if row.node.branch?
        @tree.expanded?(row) ? @tree.collapse(row) : @tree.expand(row)
      else
        @nav.tab
      end
    end

    def move(delta)
      @nav.move(delta, @lines.map(&:length), @heights)
    end

    def read_key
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
      @out.print "\e[H\e[2J"
      if rows < 12 || cols < 45
        @out.print "Terminal too small (45 x 12 required). Q quits."
        @heights = [1, 1, 1]
        @lines = lines
        @out.flush
        return
      end
      left = [cols / 3, 34].min
      right = cols - left - 1
      top = (rows - 6) / 2
      bottom = rows - top - 6
      @heights = [top, top, bottom]
      widths = [left, right, cols]
      @lines = lines.each_with_index.map do |items, index|
        index.zero? ? items : items.flat_map { |item| clean(item).scan(/.{1,#{widths[index] - 2}}/).then { |parts| parts.empty? ? [""] : parts } }
      end
      @out.puts fit("FERAL / #{@project.name} | #{@context.configuration}", cols)
      @out.puts heading(0, left) + " " + heading(1, right)
      top.times { |row| @out.puts cell(0, row, left) + " " + cell(1, row, right) }
      @out.puts heading(2, cols)
      bottom.times { |row| @out.puts cell(2, row, cols) }
      @out.print fit("Tab: focus | Arrows: tree | c: configure | r: refresh | q: quit", cols)
      @out.flush
    end

    def heading(index, width)
      marker = @nav.focus == index ? "> " : "  "
      fit("#{marker}#{PANES[index]} [#{@lines[index].length}]", width)
    end

    def cell(index, row, width)
      offset = @nav.offsets[index] + row
      selected = index.zero? && offset == @nav.selection
      fit("#{selected ? '>' : ' '} #{@lines[index][offset]}", width)
    end
  end
end
