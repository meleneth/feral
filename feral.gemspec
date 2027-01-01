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
  s.add_dependency "cmake-ast", "= 0.1.0"
  s.add_dependency "dast", "= 0.1.0"
  s.add_dependency "gast", "~> 0.1.0"
end
