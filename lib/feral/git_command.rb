require "open3"
require "shellwords"

module Feral
  # NATIVE SUBPROCESS EXCEPTION: see README's Git boundary decision.
  # ruby-git 6.0.0 public APIs cannot express our literal path-scoped commits
  # or protected bootstrap merges (ff-only, no-overwrite-ignore, unrelated
  # histories). The gem itself invokes git; its internal command API is not
  # stable. Keep the required native semantics in this ONE execution boundary.
  class GitCommand
    SELECTORS = %w[GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
                   GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
                   GIT_NAMESPACE GIT_PREFIX GIT_SHALLOW_FILE
                   GIT_QUARANTINE_PATH GIT_IMPLICIT_WORK_TREE].freeze

    Result = Data.define(:stdout, :stderr, :status) do
      def success? = status.success?
    end

    # Return a child-only environment; do not mutate the caller's ENV.
    # Sanitize after merging overrides so an override cannot redirect Git.
    def self.environment(env = ENV)
      env.to_h.merge(SELECTORS.to_h { |key| [key, nil] })
    end

    def initialize(root, env: ENV)
      @root = File.realpath(root)
      @env = env
    end

    # Keep stdout, stderr and native exit status separate. In particular,
    # git diff --quiet returns 1 for differences rather than execution failure.
    def capture(*args, env: {})
      child_env = self.class.environment(@env.to_h.merge(env))
      stdout, stderr, status = Open3.capture3(child_env, "git", "-C", @root, *args)
      Result.new(stdout, stderr, status)
    end

    def run(*args, env: {})
      result = capture(*args, env: env)
      return result.stdout if result.success?
      detail = result.status.signaled? ? "signal #{result.status.termsig}" : "exit #{result.status.exitstatus}"
      diagnostics = [result.stdout, result.stderr].reject(&:empty?).join("\n").strip
      raise Error, "git #{args.shelljoin} failed in #{@root} (#{detail}): #{diagnostics}"
    end
  end
end
