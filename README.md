# Feral

Convention-driven C++ project tooling. Cast (CMake::AST) owns CMake syntax. Feral owns project context, generators and build orchestration.

## Development

Ruby 3.2+, CMake 3.20+, C++ compiler, Git. Run `bundle install`, then `bundle exec rake`. GitLab CI only. Cast is pinned to the verified Git revision in the development Gemfile; neither gem is assumed published.

```sh
bundle exec feral new example
cd example
# From an installed Feral environment:
feral status
feral build
feral test
feral run
feral activate release
feral explain build
feral_bare build --project /absolute/path/example/Feralfile --configuration release
```

The initial slice supports Linux desktop, debug and release configurations, C++20, strict GNU/Clang warnings and a dependency-free CTest smoke executable. Catch2, named platform profiles, Zsh integration, project mutation generators, WASM and Android are follow-up work. Feralfile is strict JSON metadata, not executable Ruby. Generated CMake remains canonical. Bare mode requires explicit absolute project/destination paths and configuration, and does not read ambient Feral context. Toolchain and subprocess environment hermeticity are separate future policies.
