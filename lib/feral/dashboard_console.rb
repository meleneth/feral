module Feral
  class DashboardConsole
    attr_reader :buffer, :lines, :offset

    def initialize
      @open = false
      @buffer = ""
      @lines = ["Feral commands: status, explain build, configure, build, test, check, lint"]
      @history = []
      @history_index = 0
      @offset = 0
    end

    def open? = @open
    def toggle = @open = !@open

    def append(value)
      incoming = value.to_s.lines.map(&:chomp)
      @lines.concat(incoming)
      @lines = @lines.last(2000)
      @offset = [@offset + incoming.size, @lines.size].min if @offset.positive?
    end

    def handle(key)
      case key
      when "\e", "\u0060", "~" then toggle
      when "\e[A"
        @history_index = [@history_index - 1, 0].max
        @buffer = @history.fetch(@history_index, "").dup
      when "\e[B"
        @history_index = [@history_index + 1, @history.size].min
        @buffer = @history.fetch(@history_index, "").dup
      when "\e[5~" then @offset = [@offset + 10, @lines.size].min
      when "\e[6~" then @offset = [@offset - 10, 0].max
      when "\u007f", "\b" then @buffer = @buffer[0...-1]
      when "\r", "\n"
        command = @buffer.strip
        @buffer = ""
        return if command.empty?
        @history << command
        @history = @history.last(100)
        @history_index = @history.size
        append("> #{command}")
        return command
      else
        @buffer += key if key.match?(/\A[[:print:]]\z/) && @buffer.size < 4096
      end
      nil
    end
  end
end
