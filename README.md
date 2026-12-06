# Feral

Convention-driven C++ project tooling. Cast (CMake::AST) owns CMake syntax. Feral owns project context, generators and build orchestration.

## Development

Ruby 3.2+, CMake 3.24+, C++ compiler, Git. Run `bundle install`, then `bundle exec rake`. GitLab CI only. Cast is pinned to the verified Git revision in the development Gemfile; neither gem is assumed published.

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

## Dependency recipes

`feral use entt --target simulation` attaches a recipe to a selected target; without `--target` it attaches to the application. `feral use manyfold` loads build functions rather than linking an application library. `sdl_ttf` ensures SDL3 is installed first. SDL3 and SDL_ttf recipes use static SDL and vendored FreeType for the initial desktop-oriented integration. Ozz is an independent runtime recipe; when using Manyfold's animation runtime, prefer its own Ozz integration instead of adding a second Ozz checkout. Browser and Android graphics builds remain unverified.

## Generated content

`feral codegen skills --target simulation` scaffolds a small Ruby catalog DSL and a deterministic C++ header generator with explicit CMake OUTPUT, DEPENDS, host Ruby discovery and consumer target dependencies. Authored files are preserved on repeat invocation. The DSL is executable Ruby and must be trusted. `feral assets models --target presentation` installs Manyfold, creates a sample triangle asset, links the generated index and embeds the cooked bundle with an explicit producer. Manyfold currently supports Linux/Android native object embedding, not browser packaging; do not assume this recipe works on WASM. Each invocation creates one named content pipeline for one consumer.

## Tracy profiling

`feral use tracy --target simulation` installs the profiling module and a stable `feral/profile.hpp` instrumentation interface for that target. Repeat for other consumers. `feral activate desktop-tracy` selects a separate RelWithDebInfo build with Tracy enabled; normal fresh build directories default to no Tracy dependency or instrumentation. The client is pinned to Tracy v0.13.1, on-demand capture, localhost-only discovery/connection policy, and no system tracing. Browser profiling is explicitly unsupported. The profiler GUI is not installed by Feral. Use `feral build` then `feral run` and attach a matching Tracy profiler separately.

## Native coverage and source tools

Install independently using `feral use coverage`, `feral use clang-format`, `feral use clang-tidy`. The GCC/gcovr coverage module instruments first-party targets in a separate `desktop-coverage` build and runs CTest before producing HTML and Cobertura XML under `build/desktop/desktop-coverage/coverage/`. Counters are reset before each run. Source filters include src/ and include/ only. `feral format` modifies source; `feral format-check` and `feral lint` are non-mutating checks. All three have equivalent CMake targets. `feral check` includes installed source checks before tests. Source tools require host Ruby and their respective clang tools; ordinary configure does not require them. Existing generated Docker/CI files are preserved and may need manual package updates.

## Generated project history

Feral initializes Git at bootstrap and commits each documented generator operation separately. Generator and formatting operations require a clean working tree. `feral configure` for Ruby, Python and Vue records the native dependency lockfile in its own commit when it changes. `feral format` commits first-party formatting only; repeated unchanged operations do not create commits. Python execution uses `uv run --locked`, requiring initial configuration. Local build products and activation state are not committed. Do not edit files concurrently with Feral. Existing project READMEs retain authored content outside the managed capability section.

All project actions (including build, test, run, activation and checks) require a clean repository at CLI dispatch. `status` and `explain` are exempt; `new` requires a nonexistent destination and bootstraps its own repository. Staging accepts explicit regular-file paths only, including bootstrap, and uses literal Git pathspecs. No broad staging fallback exists.

## Module catalog

`feral modules` lists built-in modules and dependency recipes; `feral modules --cpp` filters by supported language. `feral module info tracy` shows the installation command, target scope, prerequisites and usage. These are read-only catalog queries and do not require a project or clean Git state. `feral use quality`, `feral use docker`, and `feral use gitlab` are aliases for the existing explicit commands. Standalone Ruby, Python and Vue templates include their native tools but do not yet support separately installable modules. The registry is the dispatch boundary for C++ installations; existing transaction-aware editors retain ownership of writes and README entries.

## Inspecting installed modules

`feral module status` reports the supported catalog against the current project. `feral module doctor tracy --target simulation` checks a specific consumer. Inspection is read-only, works on dirty trees, and never runs CMake, downloads dependencies or repairs files. States are available, installed, incomplete, conflicting, outdated (recognized recipe with differing pin), prerequisite (installed dependency without the selected target binding), and unsupported. Doctor fails on states other than installed or available. These are static checks, not a substitute for a configured build or runtime tests.

## Debian packages

`feral use deb` installs CPack-based binary packaging for the primary C++ executable. Edit and commit `packaging/debian/metadata.cmake` (especially maintainer and version), then run `feral package`. This uses the native release build and writes `.deb` artifacts under `build/desktop/release/packages/`. The generated CMake target `deb` is usable without Feral. Requires Linux, CPack, dpkg and dpkg-dev; runtime shared-library dependencies are inferred by dpkg-shlibdeps. No package is installed or published automatically. Other runtime files and licenses require project-specific install rules and metadata.
