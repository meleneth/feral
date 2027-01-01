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

    def commit(message, paths:)
      paths = paths.uniq
      return false if paths.empty?
      paths.each { |path| validate_stage_path!(path) }
      git("--literal-pathspecs", "add", "--", *paths)
      _, status = capture("diff", "--cached", "--quiet", "--exit-code")
      return false if status.exitstatus == 0
      raise Error, "cannot inspect staged changes" unless status.exitstatus == 1
      staged = git("diff", "--cached", "--name-only", "-z").split("\0")
      raise Error, "unexpected staged files" unless (staged - paths).empty?
      git("--literal-pathspecs", "commit", "-m", message, "--only", "--", *paths)
      true
    end

    def assert_clean!
      raise Error, "project must be its own Git repository" unless File.realpath(git("rev-parse", "--show-toplevel").strip) == @root
      raise Error, "commit or stash existing changes before running an action" unless git("status", "--porcelain=v1", "--untracked-files=all").empty?
    end

    def transaction(message, changes:)
      assert_clean!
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
          paths = changes.keys.map { |path| relative(path) }
          actual = changed_paths
          raise Error, "unexpected concurrent changes; refusing to commit" unless (actual - paths).empty?
          changes.each do |path, (_, expected)|
            raise Error, "file changed during generation: #{relative(path)}" unless expected_file_state?(path, expected)
          end
          raise Error, "HEAD changed during generation" unless git("rev-parse", "HEAD").strip == head
          raise Error, "index changed during generation" unless git("diff", "--cached", "--name-only").empty?
          raise Error, "generated files are ignored by Git" unless (paths - actual).empty?
          commit(message, paths: paths)
        rescue StandardError
          # Never reset or clean an entire repository. On failure restore only
          # our own writes, and only while the expected bytes are still present.
          if git("rev-parse", "HEAD").strip == head
            changes.each do |path, (original, expected, mode)|
              next unless expected_file_state?(path, expected)
              if expected.nil?
                next unless original && File.realpath(File.dirname(path)) == File.dirname(path)
                File.open(path, File::WRONLY | File::CREAT | File::EXCL, mode || 0644) { |file| file.binmode; file.write(original) }
                File.chmod(mode, path) if mode
              elsif original.nil?
                File.delete(path)
              else
                File.binwrite(path, original)
              end
            end
            # A failed commit may have staged our files. Leave any unrelated
            # index entries untouched; require manual recovery if hooks changed them.
            paths = changes.keys.map { |path| relative(path) }
            git("--literal-pathspecs", "reset", "-q", head, "--", *paths) unless paths.empty?
          end
          raise
        end
      end
    end

    # External tools have a bounded write contract. Snapshot only declared
    # paths before execution; record their resulting bytes even on failure.
    def tool_transaction(message, allowed:)
      changes = {}
      transaction(message, changes: changes) do
        candidates = allowed.call.map { |path| File.expand_path(path, @root) }.uniq
        originals = candidates.to_h do |path|
          relative(path)
          raise Error, "unsafe tool path: #{path}" if File.symlink?(path) ||
            (File.exist?(path) && (!File.file?(path) || File.realpath(path) != path))
          [path, File.file?(path) ? File.binread(path) : nil]
        end
        begin
          yield
        ensure
          originals.each do |path, original|
            next unless File.file?(path) && !File.symlink?(path) && File.realpath(path) == path
            current = File.binread(path)
            changes[path] = [original, current] unless current == original
          end
        end
      end
    end

    def tracked_files
      git("ls-files", "-z").split("\0")
    end

    private

    def validate_stage_path!(path)
      raise Error, "expected explicit relative file path" unless path.is_a?(String) &&
        !path.empty? && !Pathname.new(path).absolute? &&
        path.split("/").none? { |part| %w[. .. .git].include?(part) } &&
        File.expand_path(path, @root).delete_prefix(@root + File::SEPARATOR) == path
      full = File.join(@root, path)
      if !File.exist?(full) && !File.symlink?(full)
        # Explicitly tracked removals are valid transaction paths; never stage
        # an absent arbitrary path or follow a symlinked parent.
        raise Error, "not a tracked project file: #{path}" unless tracked_files.include?(path) &&
          File.realpath(File.dirname(full)) == File.dirname(full)
      else
        raise Error, "not a regular project file: #{path}" unless File.file?(full) &&
          !File.symlink?(full) && File.realpath(full) == full
      end
    end

    def expected_file_state?(path, expected)
      if expected.nil?
        !File.exist?(path) && !File.symlink?(path)
      else
        File.file?(path) && !File.symlink?(path) && File.realpath(path) == path && File.binread(path) == expected
      end
    end

    def relative(path)
      prefix = @root + File::SEPARATOR
      raise Error, "generator path outside project" unless path.start_with?(prefix)
      path.delete_prefix(prefix)
    end

    def changed_paths
      tracked = git("diff", "--name-only", "-z", "HEAD").split("\0")
      untracked = git("ls-files", "--others", "--exclude-standard", "-z").split("\0")
      (tracked + untracked).uniq
    end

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
