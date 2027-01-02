require "open3"
require "tmpdir"
require "rbconfig"
require "shellwords"

module Feral
  # Run trusted shell composition scripts against a fresh native project.
  # Both generation and the unrelated-history merge happen off the user's
  # checkout. Only the completed, validated merge is fast-forwarded into it.
  class Bootstrap
    GIT_SELECTORS = %w[GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
                       GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
                       GIT_NAMESPACE GIT_PREFIX].freeze
    STARTER_README = "README.md"

    def initialize(cwd:, env: ENV, out: $stdout, err: $stderr)
      @root = File.realpath(cwd)
      @env = env.to_h.merge(GIT_SELECTORS.to_h { |key| [key, nil] })
      @env["FERAL_PROJECT"] = @env["FERAL_CONFIGURATION"] = nil
      @out, @err = out, err
    end

    def run(script, language: "cpp")
      raise Error, "unknown project language: #{language}" unless Project::LANGUAGES.include?(language)
      name = File.basename(@root)
      raise Error, "invalid project name from checkout directory: #{name}" unless Project::NAME.match?(name)
      unless File.realpath(git(@root, "rev-parse", "--show-toplevel").strip) == @root
        raise Error, "run feral bootstrap from the repository root"
      end
      lock_path = File.join(git(@root, "rev-parse", "--absolute-git-dir").strip, "feral.lock")
      File.open(lock_path, File::CREAT | File::RDWR, 0600) do |lock|
        raise Error, "another Feral operation is running" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
        run_locked(script, name, language)
      end
    end

    private

    def run_locked(script, name, language)
      ensure_clean(@root)
      branch = git(@root, "symbolic-ref", "--quiet", "--short", "HEAD").strip
      head = git(@root, "rev-parse", "--verify", "HEAD").strip
      if File.exist?(File.join(@root, Project::FILE)) || File.symlink?(File.join(@root, Project::FILE))
        raise Error, "already bootstrapped: #{@root}/#{Project::FILE}; use feral build or feral test"
      end
      script = starter_file(script, head)
      starter_file(STARTER_README, head)
      identity = read_identity

      Dir.mktmpdir("feral-bootstrap-") do |scratch|
        starter = File.join(scratch, "starter")
        # Avoid naming collisions between the project name and scratch helpers.
        generated = File.join(scratch, "generated", name)
        FileUtils.mkdir_p(File.dirname(generated))
        git(scratch, "clone", "--quiet", "--no-local", "--no-tags", "--", @root, starter)
        ensure_head(starter, branch, head)
        git(starter, "remote", "remove", "origin")

        bin = File.join(scratch, "bin")
        FileUtils.mkdir_p(bin)
        feral = File.join(bin, "feral")
        # Use the same Feral implementation as this process even if PATH
        # contains an older version (or this is a development checkout).
        invocation = [RbConfig.ruby, "-I", File.expand_path("..", __dir__),
                      "-rferal", "-e", "exit Feral::CLI.run(ARGV, program: 'feral')", "--"]
        File.write(feral, "#!/bin/bash\nexec #{invocation.shelljoin} \"$@\"\n")
        File.chmod(0755, feral)
        child_env = @env.merge(identity).merge(
          "PATH" => [bin, @env["PATH"] || ENV.fetch("PATH", "")].join(File::PATH_SEPARATOR),
          "FERAL_BOOTSTRAP_SOURCE" => starter
        )

        execute(child_env, scratch, feral, "new", name, "--#{language}", "--destination", generated)
        scaffold_head = git(generated, "rev-parse", "HEAD").strip
        @out.puts "Running #{script} in temporary project #{name}"
        execute(child_env, generated, "bash", "-euo", "pipefail", "--", File.join(starter, script))
        ensure_clean(generated)
        ensure_head(starter, branch, head)
        ensure_clean(starter)
        manifest = Project.new(File.join(generated, Project::FILE))
        unless manifest.name == name && manifest.language == language
          raise Error, "bootstrap script changed project identity: expected #{name}/#{language}, got #{manifest.name}/#{manifest.language}"
        end
        generated_head = git(generated, "rev-parse", "HEAD").strip
        git(generated, "merge-base", "--is-ancestor", scaffold_head, generated_head)

        validate_overlaps(starter, head, generated, generated_head)
        starter_readme = git(starter, "show", "#{head}:#{STARTER_README}")
        native_readme = git(generated, "show", "#{generated_head}:#{STARTER_README}")
        raise Error, "generated README missing Feral capabilities section" unless native_readme.include?(Documentation::START)

        # The starter clone is also the integration checkout. No merge, abort,
        # reset or stash is ever necessary in the real working tree.
        git(starter, "fetch", "--no-tags", generated, generated_head)
        git(starter, "merge", "--no-ff", "--no-commit", "--allow-unrelated-histories",
            "--no-overwrite-ignore", "-X", "ours", generated_head, env: identity)
        File.binwrite(File.join(starter, STARTER_README),
                      starter_readme + (starter_readme.end_with?("\n") ? "\n" : "\n\n") + native_readme.lines.drop(1).join.lstrip)
        git(starter, "add", "--", STARTER_README)
        git(starter, "commit", "-m", "Integrate Feral #{language} foundation [skip ci]", env: identity)
        integrated_head = git(starter, "rev-parse", "HEAD").strip
        ensure_clean(starter)

        ensure_head(@root, branch, head)
        ensure_clean(@root)
        git(@root, "fetch", "--no-tags", starter, integrated_head)
        ensure_head(@root, branch, head)
        ensure_clean(@root)
        git(@root, "merge", "--ff-only", "--no-overwrite-ignore", integrated_head, env: identity)
        @out.puts "Bootstrapped #{name}. Generated commits preserved; nothing pushed."
        @out.puts "Run feral build and feral test."
      end
    end

    def starter_file(value, head)
      path = File.expand_path(value, @root)
      relative = path.delete_prefix(@root + File::SEPARATOR)
      unless relative != path && File.file?(path) && !File.symlink?(path) && File.realpath(path) == path
        raise Error, "expected a regular starter file inside the checkout: #{value}"
      end
      entry = git(@root, "--literal-pathspecs", "ls-tree", "-z", head, "--", relative)
      unless entry.split("\0").one? && entry.match?(/\A100(?:644|755) blob /) && entry.split("\t", 2).last == "#{relative}\0"
        raise Error, "starter file must be committed: #{relative}"
      end
      relative
    end

    def validate_overlaps(starter, head, generated, generated_head)
      existing = git(starter, "ls-tree", "-r", "--name-only", "-z", head).split("\0")
      incoming = git(generated, "ls-tree", "-r", "--name-only", "-z", generated_head).split("\0")
      collisions = existing.flat_map do |left|
        incoming.filter_map do |right|
          next if left == STARTER_README && right == STARTER_README
          "#{left} / #{right}" if left == right || left.start_with?("#{right}/") || right.start_with?("#{left}/")
        end
      end
      raise Error, "unexpected generated path overlaps: #{collisions.join(', ')}" unless collisions.empty?
    end

    def ensure_clean(root)
      status = git(root, "status", "--porcelain=v1", "--untracked-files=all")
      raise Error, "checkout is not clean: #{root}\n#{status}" unless status.empty?
    end

    def ensure_head(root, branch, head)
      actual_branch = git(root, "symbolic-ref", "--quiet", "--short", "HEAD").strip
      actual_head = git(root, "rev-parse", "HEAD").strip
      unless actual_branch == branch && actual_head == head
        raise Error, "checkout changed during bootstrap: expected #{branch}@#{head}, got #{actual_branch}@#{actual_head}"
      end
    end

    def read_identity
      %w[AUTHOR COMMITTER].each_with_object({}) do |role, identity|
        value = git(@root, "var", "GIT_#{role}_IDENT").strip
        match = value.match(/\A(.+) <([^<>]+)> \d+ [+-]\d{4}\z/)
        raise Error, "cannot resolve Git #{role.downcase} identity: #{value}" unless match
        identity["GIT_#{role}_NAME"] = match[1]
        identity["GIT_#{role}_EMAIL"] = match[2]
      end
    end

    def git(root, *args, env: {})
      output, error, status = Open3.capture3(@env.merge(env), "git", "-C", root, *args)
      raise Error, "git #{args.join(' ')} failed in #{root}: #{error.empty? ? output.strip : error.strip}" unless status.success?
      output
    end

    def execute(env, root, *argv)
      # Stream output for long generation/build passes while retaining the
      # offending script/command and its exit status in Feral's diagnostic.
      status = nil
      Open3.popen2e(env, *argv, chdir: root) do |input, output, wait|
        input.close
        output.each_line { |line| @out.write(line); @out.flush }
        status = wait.value
      end
      return if status.success?
      detail = status.signaled? ? "signal #{status.termsig}" : "exit #{status.exitstatus}"
      raise Error, "bootstrap command failed (#{detail}): #{argv.shelljoin}; original checkout was not merged"
    end
  end
end
