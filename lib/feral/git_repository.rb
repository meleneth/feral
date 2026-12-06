require "open3"

module Feral
  class GitRepository
    def initialize(root)
      @root = File.realpath(root)
    end

    def init
      git("init", "-b", "main")
      identity!
    end

    def commit(message)
      git("add", "-A", "--", ".")
      _, status = capture("diff", "--cached", "--quiet", "--exit-code")
      return false if status.exitstatus == 0
      raise Error, "cannot inspect staged changes" unless status.exitstatus == 1
      git("commit", "-m", message)
      true
    end

    def transaction(message)
      raise Error, "project must be its own Git repository" unless File.realpath(git("rev-parse", "--show-toplevel").strip) == @root
      raise Error, "commit or stash existing changes before running a generator" unless git("status", "--porcelain=v1", "--untracked-files=all").empty?
      identity!
      head = git("rev-parse", "HEAD").strip
      # Serialize cooperating Feral generators; refuse rather than mix changes.
      lock_path = File.join(git("rev-parse", "--absolute-git-dir").strip, "feral.lock")
      File.open(lock_path, File::RDWR | File::CREAT, 0600) do |lock|
        raise Error, "another Feral operation is running" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
        raise Error, "repository changed before mutation" unless git("rev-parse", "HEAD").strip == head &&
          git("status", "--porcelain=v1", "--untracked-files=all").empty?
        begin
          yield
          commit(message)
        rescue StandardError
          # Only recover when our original HEAD is still current.
          if git("rev-parse", "HEAD").strip == head
            git("reset", "--hard", head)
            git("clean", "-fd", "--", ".")
          end
          raise
        end
      end
    end

    private

    def identity!
      git("var", "GIT_AUTHOR_IDENT")
      git("var", "GIT_COMMITTER_IDENT")
    end

    def capture(*args)
      # Prevent ambient Git repository/index selectors from redirecting a mutation.
      env = %w[GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES].to_h { |key| [key, nil] }
      stdout, stderr, status = Open3.capture3(env, "git", "-C", @root, *args)
      [stdout + (status.success? ? "" : stderr), status]
    end

    def git(*args)
      output, status = capture(*args)
      raise Error, "git #{args.first} failed: #{output.strip}" unless status.success?
      output
    end
  end
end
