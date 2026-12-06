require "simplecov"
SimpleCov.start
require "feral"
require "tmpdir"
require "stringio"

# Test repositories use an explicit identity without modifying the host Git config.
ENV["GIT_AUTHOR_NAME"] = ENV["GIT_COMMITTER_NAME"] = "Feral Tests"
ENV["GIT_AUTHOR_EMAIL"] = ENV["GIT_COMMITTER_EMAIL"] = "feral-tests@example.invalid"
