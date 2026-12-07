require "io/console"
require "stringio"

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
          when "\r", "\n" then @nav.tab if @nav.focus.zero?
          when "r" then refresh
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
      @entries = []
      add("Overview", ["Project: #{@project.name}", "Language: #{@project.language}",
        "Root: #{@project.root}", "Configuration: #{@context.configuration}",
        "Manifest schema: #{@project.metadata['schema']}"],
        @project.metadata.fetch("runtime", {}).map { |key, value| "#{key}: #{value.inspect}" })
      add("Build layout", @project.build_layout.map { |key, value| "#{key}: #{Array(value).join(', ')}" },
        @project.dependency_layout.map { |key, value| "#{key}: #{Array(value).join(', ')}" })
      if @project.language == "cpp"
        inventory = CMakeInventory.new(@project.root)
        {"Targets"=>inventory.targets, "Dependencies"=>inventory.dependencies, "Links"=>inventory.links}.each do |label, entries|
          add(label, ["#{entries.size} declarations", *inventory.errors],
            entries.flat_map { |entry| ["#{entry.kind}: #{entry.name}", "  #{entry.source}", "  #{entry.arguments.join(' ')}", ""] })
          entries.each do |entry|
            add("  #{entry.name}", ["Kind: #{entry.kind}", "Source: #{entry.source}", "Nested: #{entry.nested}"], entry.arguments)
          end
        end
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

    def add(label, info, bespoke)
      @entries << Entry.new(label: label, info: info, bespoke: bespoke)
    end

    def lines
      entry = @entries.fetch(@nav.selection)
      [@entries.map(&:label), entry.info, entry.bespoke]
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
      @out.print fit("Tab / Shift-Tab: focus | Up/Down/PgUp/PgDn: move | r: refresh | q: quit", cols)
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
