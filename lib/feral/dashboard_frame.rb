require_relative "dashboard_theme"

module Feral
  # Pure terminal cell compositor. Layout, clipping and semantic pens are
  # resolved before emitting terminal control sequences.
  class DashboardFrame
    Cell = Struct.new(:char, :fg, :bg)
    Rect = Struct.new(:x, :y, :w, :h)
    attr_reader :rects

    def initialize(rows, cols)
      @rows, @cols = rows, cols
      @cells = Array.new(rows) { Array.new(cols) { Cell.new(" ", :text, :background) } }
      return unless usable?
      left = [[cols * 34 / 100, 24].max, cols - 28].min
      top = (rows - 6) * 48 / 100
      @rects = [
        Rect.new(0, 3, left, rows - 6),
        Rect.new(left, 3, cols - left, top),
        Rect.new(left, 3 + top, cols - left, rows - 6 - top)
      ]
    end

    def usable? = @rows >= 18 && @cols >= 60
    def heights = rects.map { |r| r.h - 2 }

    def prepare(lists)
      lists.each_with_index.map do |items, index|
        width = rects[index].w - 4
        index.zero? ? items.map { |item| clean(item) } :
          items.flat_map { |item| wrap(item, width) }
      end
    end

    def compose(project:, configuration:, git:, pages:, active_page:, visual_title:, lines:, navigation:, notice:)
      put(0, 0, " FERAL / #{project}", width: @cols, fg: :title, bg: :panel)
      put(0, 1, " #{configuration}  |  #{git}", width: @cols, fg: :muted, bg: :panel)
      x = 0
      pages.each_with_index do |name, index|
        label = " #{index + 1} #{name} "
        active = index == active_page
        put(x, 2, label, width: label.length, fg: active ? :background : :text, bg: active ? :focus : :panel)
        x += label.length
      end
      put(x, 2, "", width: @cols - x, bg: :panel)
      ["Navigator", "Information", visual_title].each_with_index do |title, index|
        r = rects[index]
        offset = navigation.offsets[index]
        total = lines[index].length
        border(r, "#{title} #{total.zero? ? '0' : "#{offset + 1}-#{[offset + heights[index], total].min}/#{total}"}",
          focused: navigation.focus == index)
        heights[index].times do |row|
          at = row + offset
          item = lines[index][at]
          selected = index.zero? && at == navigation.selection
          fg = selected ? :text : role(item)
          bg = selected ? :selection : :background
          put(r.x + 1, r.y + row + 1, "#{selected ? '>' : ' '} #{item}", width: r.w - 2, fg: fg, bg: bg)
        end
      end
      put(0, @rows - 3, " #{notice || 'Ready'}", width: @cols, fg: notice ? :warning : :good, bg: :panel)
      put(0, @rows - 2, " Tab: focus   Arrows: navigate   Enter: open   PgUp/PgDn: scroll", width: @cols, fg: :muted, bg: :panel)
      put(0, @rows - 1, " 1-5: screens  /: search  \u0060: console  c: configure  r: refresh  q: quit", width: @cols, fg: :muted, bg: :panel)
    end

    def overlay(console)
      h = [@rows * 2 / 3, @rows - 3].min
      r = Rect.new(0, 0, @cols, h)
      h.times { |y| put(0, y, "", width: @cols, bg: :console) }
      border(r, "FERAL console | Esc or \u0060 closes", focused: true)
      log = console.lines.flat_map { |line| wrap(line, @cols - 4) }
      count = h - 4
      start = [log.size - count - console.offset, 0].max
      log.drop(start).take(count).each_with_index do |line, index|
        put(2, index + 1, line, width: @cols - 4, fg: role(line), bg: :console)
      end
      put(1, h - 3, " Up/Down: history  PgUp/PgDn: scrollback  Ctrl-C: cancel", width: @cols - 2, fg: :muted, bg: :console)
      put(1, h - 2, "> #{console.buffer[-(@cols - 5)..] || console.buffer}_", width: @cols - 2, fg: :title, bg: :panel)
    end

    def plain
      @cells.map { |row| row.map(&:char).join }.join("\n")
    end

    def render(out:)
      unless usable?
        put(0, 0, "Terminal too small (60 x 18 required). Resize or press q.", width: @cols, fg: :warning)
      end
      return plain.lines.map.with_index { |line, index| "\e[#{index + 1};1H#{line.chomp}" }.join unless DashboardTheme.enabled?(out)
      @cells.map.with_index do |row, index|
        last = nil
        rendered = row.map do |cell|
          pair = [cell.fg, cell.bg]
          prefix = pair == last ? "" : DashboardTheme.pen(foreground: cell.fg, background: cell.bg)
          last = pair
          prefix + cell.char
        end.join
        "\e[#{index + 1};1H" + rendered
      end.join + DashboardTheme.pen
    end

    private

    def clean(value)
      # Terminal cell widths are predictable for ASCII and the UI's box glyphs.
      value.to_s.gsub(/[[:cntrl:]]/, " ").gsub(/[^\x20-\x7e\u2500-\u257f\u2580-\u259f\u25a0-\u25ff]/, "?")
    end

    def wrap(value, width)
      clean(value).scan(/.{1,#{width}}/).then { |parts| parts.empty? ? [""] : parts }
    end

    def role(value)
      case value.to_s
      when /conflicting|error|failed/i then :error
      when /incomplete|unverified|warning/i then :warning
      when /\binstalled\b|\[active\]|^Exit: 0$/i then :good
      else :text
      end
    end

    def put(x, y, text, width:, fg: :text, bg: :background)
      return unless y.between?(0, @rows - 1) && width.positive?
      clean(text)[0, width].ljust(width).each_char.with_index do |char, index|
        at = x + index
        @cells[y][at] = Cell.new(char, fg, bg) if at.between?(0, @cols - 1)
      end
    end

    def border(r, title, focused:)
      fg = focused ? :focus : :border
      put(r.x, r.y, "┌" + "─" * (r.w - 2) + "┐", width: r.w, fg: fg)
      label = " #{focused ? '● ' : ''}#{title} "
      put(r.x + 2, r.y, label, width: [label.length, r.w - 4].min, fg: focused ? :focus : :muted)
      (1...r.h - 1).each do |offset|
        put(r.x, r.y + offset, "│", width: 1, fg: fg)
        put(r.x + r.w - 1, r.y + offset, "│", width: 1, fg: fg)
      end
      put(r.x, r.y + r.h - 1, "└" + "─" * (r.w - 2) + "┘", width: r.w, fg: fg)
    end
  end
end
