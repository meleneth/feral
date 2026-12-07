require "open3"

module Feral
  # Owned subprocess, drained by the terminal event loop. No reader thread
  # touches view state. A command owns its own process group.
  class DashboardJob
    attr_reader :reader

    def running? = !@child.nil?
    def success? = @status&.success? == true

    def start(argv, cwd:)
      raise ArgumentError, "command already running" if running?
      stdin, @reader, @child = Open3.popen2e(*argv, chdir: cwd, pgroup: true)
      stdin.close
      @pending = +"".b
      @status = nil
    end

    def poll
      return unless running?
      if @reader
        # Bound work per event-loop tick, even for a verbose build.
        16.times do
          chunk = @reader.read_nonblock(8192, exception: false)
          break if chunk == :wait_readable
          if chunk.nil?
            @reader.close
            @reader = nil
            yield decode(@pending) unless @pending.empty?
            @pending.clear
            break
          end
          @pending << chunk.b
          while (newline = @pending.index("\n"))
            yield decode(@pending.slice!(0, newline + 1))
          end
          if @pending.bytesize > 65536
            yield decode(@pending.slice!(0, 65536))
          end
        end
      end
      return if @reader || @child.alive?
      @status = @child.value
      @child = nil
      yield(@status.signaled? ? "Signal: #{@status.termsig}" : "Exit: #{@status.exitstatus}")
    end

    def cancel
      return unless running?
      Process.kill("INT", -@child.pid)
    rescue Errno::ESRCH
      nil
    end

    def close
      return unless running?
      begin
        Process.kill("TERM", -@child.pid)
      rescue Errno::ESRCH
        nil
      end
      unless @child.join(0.5)
        begin
          Process.kill("KILL", -@child.pid)
        rescue Errno::ESRCH
          nil
        end
        @child.join
      end
      @reader&.close
      @reader = @child = nil
    end

    private

    def decode(bytes)
      bytes.dup.force_encoding(Encoding::UTF_8).scrub
    end
  end
end
