require_relative "lib/feral/version"
Gem::Specification.new do |s|
  s.name = "feral"
  s.version = Feral::VERSION
  s.authors = ["Meleneth"]
  s.summary = "Convention-driven C++ project tooling"
  s.homepage = "https://github.com/meleneth/feral"
  s.required_ruby_version = "~> 4.0"
  s.files = Dir["lib/**/*.rb", "lib/feral/templates/cmake/*.cmake", "exe/*", "README.md"]
  s.bindir = "exe"
  s.executables = %w[feral feral_bare]
  s.add_dependency "tomlrb", "~> 2.0"
  s.add_dependency "tty-prompt", "~> 0.23"
  # Git-only prerequisite names and their runtime requirements are declared
  # together. Gemfile owns the corresponding immutable source revisions.
  git_dependencies = {
    "cmake-ast" => "= 0.1.0",
    "dast" => "= 0.1.0",
    "gast" => "~> 0.1.0"
  }
  git_dependencies.each { |name, requirement| s.add_dependency name, requirement }
  s.metadata["feral_git_dependencies"] = git_dependencies.keys.join(",")
end
