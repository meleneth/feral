# Feral

**Bootstrap a project. Add capabilities. Keep the native build.**

Feral is a command-line project lifecycle tool for C++, Ruby, Python and Vue. It generates working projects, adds libraries and development tooling, and records changes in Git.

Once generated, your project builds with its own native tools. **Neither Feral nor Cast is required to build it.**

## Install

Requires Ruby 4 and Git with a configured author identity. Install the native toolchain for your project language separately.

```sh
git clone https://github.com/meleneth/feral.git
(cd feral && bash install.sh)
```

The installer places `feral` and `feral_bare` in `~/.local/bin` by default. Make sure that directory is on your PATH. For updates and uninstall, see [installation details](#installation-details).

## Transactional bootstrap for a new Git repository

Initialize a new Git repository with a committed README.md and a committed
bootstrap.sh. Put the following invocation on the **first line** of that
starter README (it can be inline code):

```sh
feral bootstrap bootstrap.sh
```

Write the script as ordinary shell commands, relative to the fresh project:

```bash
#!/usr/bin/env bash
set -euo pipefail

feral library simulation
feral link example simulation
feral codegen skills --target simulation
feral use quality
feral use coverage
```

Replace `example` with the real repository directory name. Invoke bootstrap
from the clean repository root on an attached branch with an initial commit.
The directory name determines the project name; C++ is the default, or pass
`--cpp`, `--ruby`, `--python`, or `--vue` explicitly. The script is executed with
Bash in the generated project; `FERAL_BOOTSTRAP_SOURCE` points at a disposable
copy of the committed starter files. The original bootstrap script stays in
the resulting project. Commit any authored generated files within the script
before returning, and use ordinary Feral commands for everything else.

Feral generates a fresh native project and runs the script entirely in a
temporary repository using the same Feral version. It rejects dirty worktrees,
unexpected generated path overlaps, uncommitted generated changes, and an
already bootstrapped project. It merges the generated history with a disposable
copy of the starter, preserving the authored README and appending generated
capability documentation. Only after success does it fast-forward the original
checkout. Failure cleans up the temporary repositories without discarding
the user's files. Nothing is pushed. Generated commits are retained; ignored
build caches and local activation state are not transferred.

The script is trusted shell code, not a security sandbox: it must not use
absolute paths to mutate the original checkout or push. Do not edit the original
checkout concurrently. Run `feral build` and `feral test` after integration,
or include them in the script to gate publication of the generated scaffold.

## Usage

Create and run a C++ project (requires CMake 3.31.6+ and a C++20 compiler):

```sh
feral new example --cpp
cd example
feral build
feral test
feral run
```

Add capabilities without hand-editing CMake:

```sh
feral library simulation
feral use entt --target simulation
feral link example simulation
feral build
feral test
```

Generated static libraries publish the project-root `include/` directory as a
native CMake PUBLIC usage requirement. A library and any target linking it
can include headers such as `"example/simulation.hpp"` without repeating
include paths. To repair an older Feral-generated library, rerun
`feral library simulation` from a clean checkout; existing sources and
equivalent public include declarations are preserved.

Other languages (run from a directory outside an existing project):

```sh
feral new service --ruby
feral new analytics --python
feral new dashboard --vue
```

Run `feral configure` inside each project to resolve dependencies and record its native lockfile.

Already have a CMake project? Run `feral build` or `feral test` directly; a Feralfile is not required for native lifecycle commands. When you want Feral to manage or modify the project, run `feral init --dry-run` from a clean, committed repository, then `feral init` to adopt it. Run `feral` without arguments for project status/the managed dashboard, or `feral modules` to explore the available capabilities.

## What Feral gives you

- **Working scaffolds:** C++/CMake, Ruby/Bundler, Python/uv and Vue/Vite projects with language-native builds, tests and development conventions.
- **Composable C++ projects:** create static libraries, wire targets, install dependency recipes and integrate libraries such as EnTT, Boost.SML, eventpp, SDL3, Vulkan, Catch2 and Tracy.
- **Multi-platform builds:** native Linux, Windows AMD64 cross-compilation, Android APKs and browser WebAssembly, with standalone build entry points.
- **Engineering tooling:** strict warnings, sanitizer profiles, coverage, formatting, lint, profiling, Debian containers and GitLab CI.
- **Generated content:** wire Ruby DSL code generation and Manyfold asset cooking directly into native CMake build dependencies.
- **Release engineering:** collect curated platform artifacts, reproducible ZIPs, checksums and inventory; generate native Debian packages.
- **Inspectable and repeatable changes:** project dashboard, module status and doctor checks, explicit native invocations, Git commits for logical changes and idempotent generation.
- **No build-time lock-in:** native manifests and build files remain authoritative. Stop using Feral whenever you like.

Feral is still early-stage. Linux desktop C++ is its primary target; the other language adapters and cross-platform paths are implemented but the full downstream verification matrix remains outstanding. See the [capability matrix](#capability-matrix) for specific limitations.

Jump to [examples](#examples), [technical reference](#technical-reference), [command reference](#command-reference), [supported technologies](#build-independence-and-supported-technologies), or [development details](#development-and-limitations).

## Examples

Feral defaults to six parallel compile jobs per C++ build. Set
`CMAKE_BUILD_PARALLEL_LEVEL=2 feral build` to use two, for example. Independent
builds each get their own limit. Newly generated Docker, GitLab, Android,
Windows and browser builds use the same default. Run `feral use windows-amd64`
or `feral use browser` again to update an unmodified older driver.

### Build without Feral

The generated project includes CMake, a C++20 executable, a CTest smoke test, strict GNU/Clang warnings, a compilation database, Git and a README. C++ is the default language if none is specified.

Without Feral, the same project can be built using:

```sh
cmake -S . -B build/native -DCMAKE_BUILD_TYPE=Debug
cmake --build build/native
ctest --test-dir build/native --output-on-failure
./build/native/example
```

### Example: a Fairlanes-style foundation

The following is an example of composing a C++ game-oriented project. It is a scaffold, not a game engine or a verified complete Fairlanes port.

```sh
#!/usr/bin/env bash
set -euo pipefail

feral new adventure
cd adventure

feral library simulation
feral library presentation

feral use entt --target simulation
feral use sml --target simulation
feral use eventpp --target simulation
feral use json --target simulation
feral use fmt
feral use sdl3 --target presentation
feral use sdl_ttf --target presentation
feral use catch2

feral link adventure simulation
feral link adventure presentation

feral codegen skills --target simulation
feral assets models --target presentation

feral use tracy --target simulation
feral use tracy --target presentation
feral use quality
feral use coverage
feral use clang-format
feral use clang-tidy
feral use docker
feral use gitlab
feral use deb

feral activate desktop
feral build
feral test
```

A smaller runnable-script example is in [examples/fairlanes-foundation.sh](examples/fairlanes-foundation.sh). The full graphics and asset integration has not yet been verified end to end. Generated application code still starts as a console scaffold; installing SDL does not create an SDL application loop.

### Android APK

```sh
feral new mobile_demo --cpp
cd mobile_demo
feral use android
feral build --configuration android
adb install -r android/app/build/outputs/apk/debug/app-debug.apk
```

Standalone: `bash android/build-in-docker.sh`. See [Android build details](#android-apk-build).

### Windows AMD64 from Linux

From a clean C++ project with Docker:

```sh
feral use windows-amd64
feral cross-build
```

Standalone: `bash tools/cross-build-windows-amd64.sh`. See [cross-build details](#windows-amd64-cross-build).

### Build for the web

```sh
feral new glasshouse --cpp
cd glasshouse
feral use browser
# Activate an externally installed Emscripten SDK first.
feral build --configuration browser-release
feral run --configuration browser-release
```

Standalone: `bash tools/build-browser.sh Release` and `bash tools/serve-browser.sh Release`. See [browser build details](#browser-webassembly).

### Generate code and cook assets

Using the targets in the game foundation example:

```sh
feral codegen skills --target simulation
feral assets models --target presentation
```

Adds a Ruby-to-C++ generation pipeline and a Manyfold asset pipeline with explicit build dependencies. See [generated content](#generated-content).

### Package a release

From a clean C++ project:

```sh
feral use release
# Edit and commit packaging/release.json, then build its declared inputs.
feral release
```

Collects staged artifacts, checksums and a manifest. Standalone: `python3 tools/package-release.py`. See [release engineering](#release-engineering).

### Build a Debian package

From a clean C++ project:

```sh
feral use deb
# Edit and commit packaging/debian/metadata.cmake.
feral package
```

See [Debian packaging details](#debian-packaging).

## Technical reference

### Language adapters

| Capability | C++ | Ruby | Python | Vue |
|---|---|---|---|---|
| Native tooling | CMake 3.31.6+, C++20 | Ruby 4, Bundler | Python 3.11+, uv | Node.js, pnpm, Vite |
| Build | CMake | Bundler dependency check | uv build | Vite + vue-tsc |
| Test | CTest / optional Catch2 | RSpec | pytest | Vitest |
| Coverage | Optional gcovr | SimpleCov | pytest-cov | V8 coverage |
| Format | Optional clang-format | RuboCop Layout | Ruff | Prettier |
| Lint | Optional clang-tidy | RuboCop | Ruff + mypy | ESLint |
| Run | Native executable | app.rb | application module | Vite on port 12333 |
| Lockfile | Recipe revision pins | Gemfile.lock | uv.lock | pnpm-lock.yaml |

Ruby, Python and Vue include their engineering tools at bootstrap. Separately installable modules and the structural generators currently target C++ only. Python execution uses locked dependency resolution after configuration. Mixed-language components within one Feral project are planned.

### Capability matrix

Status describes implementation, not end-to-end verification. Partial means only the stated subset exists; planned means no implementation yet.

| Capability | C++ | Ruby | Python | Vue |
|---|---|---|---|---|
| Native scaffold and lifecycle | Implemented | Implemented | Implemented | Implemented |
| Schema 2 layout contract | Implemented | Implemented | Implemented | Implemented |
| Configuration selection | Multiple profiles | Default only | Default only | Default only |
| Language-specific dashboard | Implemented | Gem declarations and installed inventory | Dependency groups and installed inventory | Packages, scripts and installed tree |
| Static dependency inspection | CMake AST | Ripper AST (literal declarations; partial) | TOML dependency groups | package.json |
| Native interrogation | CMake File API | bundle list (installed) | uv pip list (installed) | pnpm list (installed tree) |
| Structural generators | Static libraries, links, recipes, generated content | Planned | Planned | Planned |
| Framework-specific extensions | Planned | Rails planned | FastAPI planned | Planned |
| Docker / GitLab generation | C++ modules | Planned | Planned | Planned |
| Windows AMD64 cross-build | Docker / MinGW-w64 | — | — | — |
| Android APK | SDL3 starter or adopted Gradle/NDK project | — | — | — |
| Browser WebAssembly | Emscripten CMake profiles, static web artifacts | — | — | — |
| Release engineering | Curated ZIPs and existing packages, checksums and inventory | — | — | — |

Update this matrix whenever a capability changes. The dashboard screen registry selects language-specific rendering and actions; it does not imply support for unimplemented operations.

### Modules and recipes

Modules install development capabilities. Recipes capture the acquisition, build configuration and exported targets of external libraries. Both are discoverable through the same registry.

```sh
feral modules
feral modules --cpp
feral module info tracy
feral use tracy --target simulation
feral module status
feral module doctor tracy --target simulation
```

| Module | Scope | Purpose |
|---|---|---|
| quality | Project | Strict compiler diagnostics and sanitizer profiles |
| coverage | Project | Native GCC/gcovr coverage |
| clang-format | Project | Formatting and format verification |
| clang-tidy | Project | Compilation-database-based linting |
| catch2 | Project | Catch2 3.16.1 and CTest integration |
| tracy | Target | Opt-in performance profiling |
| vulkan | Target | Native Vulkan 1.2 SDK, offline shaders and Debian build dependencies |
| manyfold | Project | Offline asset cooking and embedding |
| docker | Project | Debian Trixie build environment |
| windows-amd64 | Project | Docker-hosted MinGW-w64 Windows Release build |
| android | Project | Native SDL3 Android APK scaffold or existing pipeline adoption |
| browser | Project | Emscripten build, asset preload and local static serving |
| release | Project | Versioned local artifact packaging and SHA-256 inventory |
| gitlab | Project | Debug, release, sanitizer and lint CI matrix |
| deb | Project | CPack Debian binary packaging |

| Dependency recipe | Exported target |
|---|---|
| entt | EnTT::EnTT |
| sml | Boost::sml |
| eventpp | eventpp::eventpp |
| json | nlohmann_json::nlohmann_json |
| fmt | fmt::fmt |
| sdl3 | SDL3::SDL3 |
| sdl_ttf | SDL3_ttf::SDL3_ttf |
| ozz | ozz_animation |

Target-scoped recipes default to the primary executable. SDL_ttf installs SDL3 first if needed, and the prerequisite gets its own commit. Both SDL recipes prefer compatible installed CMake packages (SDL3 3.2.6+, SDL3_ttf 3.2.2+; on Debian, install `libsdl3-dev` and `libsdl3-ttf-dev`). AUTO falls back to pinned sources (SDL 3.4.22 and SDL_ttf 3.2.2 with vendored FreeType) when necessary. SOURCE forces source acquisition; SYSTEM fails rather than fetching missing or incompatible packages. Configure with `-DFERAL_DEPENDENCIES=SYSTEM` or `SOURCE` to override AUTO. SDL_ttf is never taken from a system package when the SDL3 provider is source-built. CMake prints the chosen provider. Ozz can be installed independently, but prefer Manyfold's own Ozz integration when using its animation runtime to avoid duplicate checkouts.

Recipe release pins are centralized in `lib/feral/dependency_versions.rb`. Feral maintenance CI audits the latest stable upstream releases; generation itself never consults a moving release endpoint. Run `feral dependency audit` anywhere to check for stale pins or failed lookups. Run `feral dependency upgrade` from a clean C++ project to migrate installed recipes from recognized generated revisions, retaining target bindings and rejecting conflicts. Each migration commits separately. Authored arbitrary dependency pins are not changed.

For dependencies without a recipe, use `feral dependency OWNER/REPO@REVISION` followed by `feral link TARGET DEPENDENCY`. Prefer immutable commit pins when reproducibility matters.

#### Vulkan SDK and shader builds

```sh
feral use vulkan --target renderer
```

The target receives Vulkan 1.2 linkage and a CMake helper for offline shaders:

```cmake
feral_compile_shader(renderer shaders/mesh.vert shaders/mesh.vert.spv)
feral_compile_shader(renderer shaders/mesh.frag shaders/mesh.frag.spv shaders/shared.glsl)
```

The final optional arguments are explicit shader include dependencies. Output
paths are relative to the build directory; the host shader compiler is not a
runtime dependency. The renderer may expose Vulkan types through its public
library API. Debian build containers and GitLab CI acquire libvulkan-dev,
glslang-tools and mesa-vulkan-drivers. On a native Debian workstation install
those packages with the distro package manager. Existing exact generated package
layers migrate in place; ambiguous customized package layers fail without
overwriting authored content. Installation works before or after Docker and CI
generation.

#### Inspecting installations

`module status` reports structural state; `module doctor` returns nonzero for states other than installed or available.

| State | Meaning |
|---|---|
| available | Not installed |
| installed | Expected static configuration and documentation present |
| prerequisite | Present but not attached to the selected target |
| incomplete | Missing required configuration, files or documentation |
| conflicting | Ambiguous or incompatible configuration |
| outdated | Revision differs from the catalog pin, not necessarily older |
| unsupported | Wrong project language |

Inspection is read-only: it neither runs CMake nor downloads or repairs anything. Target-scoped inspection defaults to the primary executable; use --target for other consumers. These checks do not prove that a module builds or functions at runtime.

### Development contexts

```sh
feral activate desktop
feral status
feral build
feral activate desktop-asan
feral test
```

| Context | Purpose |
|---|---|
| debug / desktop | Native Debug |
| release | Native Release |
| desktop-asan | AddressSanitizer |
| desktop-ubsan | UndefinedBehaviorSanitizer |
| desktop-tsan | ThreadSanitizer |
| desktop-lint | clang-tidy during compilation |
| desktop-coverage | GCC coverage instrumentation |
| desktop-tracy | RelWithDebInfo with Tracy |
| browser / browser-release | Emscripten Debug / Release builds |
| android | Gradle/NDK debug APK via checked-in Docker script |

Build directories are isolated by platform and profile under `build/<platform>/<profile>/`. Sanitizer and lint profiles require the quality module; coverage and Tracy require their respective modules. Ruby, Python and Vue have a single default context today.

#### Coverage, formatting and lint

```sh
feral use coverage
feral use clang-format
feral use clang-tidy
feral coverage
feral format
feral format-check
feral lint
```

### Native source tooling (no Feral or Ruby needed)

Once installed, run the same capabilities directly through CMake:

```sh
cmake -S . -B build/coverage -DCMAKE_BUILD_TYPE=Debug -DFERAL_COVERAGE=ON
cmake --build build/coverage --target coverage

cmake -S . -B build/native -DCMAKE_BUILD_TYPE=Debug
cmake --build build/native --target format
cmake --build build/native --target format-check
cmake --build build/native --target lint
```

Coverage requires native GCC and gcovr. The native target builds instrumented targets, resets counters within the configured build tree, runs CTest and writes HTML and Cobertura XML to the build directory's `coverage/`. Source filters cover `src/` and `include/`. Formatting uses clang-format on first-party files; lint uses LLVM 19+ run-clang-tidy against first-party compilation database entries. No Feral-generated Ruby driver is installed. Feral's lifecycle commands remain optional shortcuts to the native targets.

For existing projects generated before this change, update Feral and run `feral use coverage`, `feral use clang-format`, and `feral use clang-tidy` for the capabilities you installed. Recognized, unmodified legacy modules and helpers are migrated transactionally; customized files are never silently overwritten or deleted. The formatter and linter share a legacy helper, so the upgrade switches both installed modules before removing it.

Use `feral --help`, `feral help COMMAND`, or `feral COMMAND --help` for command usage without requiring a project.

#### Tracy

```sh
feral use tracy --target simulation
feral activate desktop-tracy
feral run
```

Include `feral/profile.hpp` and use FERAL_ZONE(), FERAL_ZONE_NAMED(name), FERAL_FRAME() and FERAL_PLOT(name, value). The module pins Tracy v0.15.1, enables on-demand localhost-only profiling, disables broadcast and system tracing, and defaults to no client dependency in ordinary fresh builds. Browser profiling is unsupported. Install and attach a matching Tracy GUI separately.

### Adopt an existing project

From a clean, committed Git repository, run `feral init --dry-run` to inspect the proposed metadata, then `feral init` to commit adoption. Use `--cpp`, `--ruby`, `--python`, or `--vue` when multiple manifests exist, and `--target NAME` to override CMake executable discovery. Adoption never configures CMake or installs dependencies. Schema 3 stores runtime hints (`default_target`, `working_directory`, `arguments`, `environment`) and C++ layout hints. `feral run --target NAME` overrides the persisted target. Set the schema 3 runtime `working_directory` to `@artifact` for applications that load assets relative to the built executable. Ambiguous targets require an explicit hint. Existing non-C++ lifecycle commands still require the adapter's native conventions. CMake subdirectory target discovery and arbitrary native presets are not yet implemented.

### Build native CMake projects without adopting them

If no enclosing Feralfile exists, Feral can infer a temporary C++ project from
the nearest ancestor `CMakeLists.txt`. From the native checkout use
`feral configure`, `feral build`, `feral test`, `feral run`, `feral clean`,
`feral check` or `feral status` directly. The ordinary desktop debug/release
profiles use `build/desktop/<profile>`. Feral does not parse user CMake before
attempting the native configuration, require a Git repository or clean
worktree, write a Feralfile, activate a profile, or commit anything for these
inferred operations. If the project already provides the complete Android
script contract, the Android profile is available as well.

An enclosing Feralfile remains authoritative, even if invalid. Use an explicit
`--project /absolute/path/CMakeLists.txt` (or project directory) to select a
different independent CMake project. Bare mode supports these explicit paths
with its usual required configuration. `feral run` selects the sole evaluated
executable; when there are several, pass `--target NAME`. CMake diagnostics are
not hidden. Mutating operations including `feral use` and persistent
`feral activate` still require explicit adoption through `feral init`.

### Feralfile and dashboard

New projects generate schema 2 JSON with the project identity, supported configurations, default configuration, dependency layout and build layout. Existing schema 1 files remain readable with adapter defaults supplied in memory. Layout contracts currently accept only the implemented adapter conventions; arbitrary directory or toolchain overrides are not supported. Native manifests remain authoritative for actual dependencies and targets. Active configuration is local in `.feral/active`, not committed metadata.

Run `feral` with no arguments from a project or its subdirectories to open the dashboard (a static report on noninteractive output). The common shell displays identity, Git state and configuration. Language-specific screens supply their own layout and inspection views. C++ can explicitly interrogate CMake after confirmation; configuration may execute project code and download dependencies. No native build or dependency manager invocation occurs on startup. Ruby, Python and Vue can explicitly inspect installed packages using bundle list, uv pip list and pnpm list respectively; these commands do not request installation. Python currently expects the project-local .venv. Ruby static inspection does not evaluate Gemfile or gemspec code and does not resolve dynamic expressions. Installed inventories are not proof that the lockfile is current. Refresh or configuration changes discard evaluated snapshots.

### Build independence and supported technologies

**Feral and its AST gems are generation-time tools, not build-time dependencies.**
Commit all generated native files. A developer or CI agent cloning an existing
project must not need to install Feral, run a Feral bootstrap, or have a Feralfile
to build the native project. Feral commands are optional developer conveniences.
Host-side Ruby used to compile project DSLs/assets is a separate native build
dependency, not the Feral gem. Network acquisition of declared dependencies may
still be necessary on the first build.

| Platform | Native tools | Standalone entry point |
|---|---|---|
| Linux C++20/23 | GCC/Clang, CMake 3.31.6+, CTest; Ninja optional | `cmake -S . -B build/native && cmake --build build/native` |
| Windows AMD64 from Linux | Docker, Debian Trixie, POSIX MinGW-w64 | `bash tools/cross-build-windows-amd64.sh` |
| Android arm64 / x86-64 | Docker, JDK 21, Gradle, Android SDK 35, NDK 28.2, SDL3 | `bash android/build-in-docker.sh` |
| Browser | Activated Emscripten SDK, CMake, Python 3 for serving | `bash tools/build-browser.sh Release` |
| Ruby | Ruby 4, Bundler, RSpec | `bundle install && bundle exec rspec` |
| Python | Python 3.11+, uv, pytest | `uv sync --locked && uv run --locked pytest` |
| Vue | Node.js, pnpm, Vite, TypeScript, Vitest | `pnpm install --frozen-lockfile && pnpm run build` |

Example: scaffold a multi-platform C++ project:

```sh
feral new example --cpp
cd example
feral use windows-amd64
feral use android
feral build
feral cross-build
feral build --configuration android
```

This builds a desktop starter, a Windows executable and an independent SDL3
Android starter. Integrate shared game libraries and platform-specific front
ends explicitly. The Windows and Android generation paths have acceptance
tests but require real Docker validation. Native library recipes are not an
implicit promise of cross-platform portability; for example Linux-specific
Vulkan SDK discovery, ELF asset embedding, and native-only tools may need
additional platform integration.

### Android APK build

The standalone build script is `bash android/build-in-docker.sh`. The default debug APK is written to `android/app/build/outputs/apk/debug/app-debug.apk`.

The Docker image installs JDK 21, SDK 35, build-tools 35.0.0,
NDK 28.2.13676358 and CMake 3.31.6. Gradle uses AGP 8.7.3 and the
wrapper and Java sources from SDL release-3.4.22. The default ABI is
arm64-v8a; use `FERAL_ANDROID_ABI=x86_64` for an emulator. Gradle owns
configuration, native compilation and APK assembly. Host Ruby remains
available for project generators. Docker SDK provisioning accepts the SDK
licenses; review them before running the image build if needed.

The generated project uses an SDLActivity and an independent shared-library
entry point in `android/native/`. Replace that starter and link your portable
game libraries; installing the module does not automatically port an existing
desktop game. Debug APKs are installable; production signing, publishing,
device execution and instrumentation tests are not implemented by Feral. Run `FERAL_TEST_ANDROID_DOCKER=1 bundle exec rspec spec/android_spec.rb` to exercise a fresh-clone APK build without Feralfile.

To adopt an existing working Android project (such as Fairlanes), provide
`android/build-in-docker.sh`, `android/build-apk.sh`, Dockerfile, Gradle
settings/build files and the Android manifest under the standard layout.
`feral init --cpp --target GAME` detects the complete contract and enables the
Android profile; `feral use android` records it without rewriting authored
Android files. Use that project's existing ABI flags, assets and build options.
Incomplete existing Android projects are rejected rather than overwritten.

### Windows AMD64 cross-build

Requires a clean C++ project on Linux with a working local Docker daemon.

The module generates a separate Dockerfile, a CMake toolchain and a
standalone build script. Without Feral installed, run:

```sh
bash tools/cross-build-windows-amd64.sh
```

The script builds a Debian Trixie / Ruby 4 compiler image using the
x86_64 MinGW-w64 POSIX-thread compiler, mounts the checkout at /workspace,
and configures and builds Release in `build/windows/amd64-release/`.
Build output is owned by the calling Linux user; the native build directory
and Dockerfile are untouched. Repeated builds reuse the Docker layer cache
and CMake build directory. Remove that Windows build directory to reset its
CMake cache. The first build requires access to the image registry, Debian
packages and any source dependencies. An ARM64 Linux host would need Docker
AMD64 emulation.

The toolchain searches target libraries and headers separately from Linux
host programs (including Ruby and shader compilers), uses SOURCE mode for
Feral recipes that support dependency modes, and prefers static MinGW runtime linkage. It builds
Windows executables but does not run them or create an installer. Project
sources and fetched dependencies must support Windows; native-only SDKs,
host executables built by dependency subprojects, runtime assets and extra
DLLs may need project-specific integration. The cross-build command always
uses Release irrespective of the active native configuration.

The opt-in Docker acceptance test checks the output's PE32+ and AMD64
machine headers:

```sh
FERAL_TEST_WINDOWS_DOCKER=1 bundle exec rspec spec/windows_cross_build_spec.rb
```

### Browser WebAssembly

Standalone equivalents: `bash tools/build-browser.sh Release` and
`bash tools/serve-browser.sh Release`. The browser directory contains
index.html, index.js, index.wasm and optional preloaded assets. Debug and
Release are isolated. Set `-DFERAL_BROWSER_WEBGL2=ON` or
`-DFERAL_BROWSER_ASSETS=/absolute/path` on the standalone build command
when compatible with your application. Build options and assets are native
CMake inputs; no Feral gem is needed. Serve on localhost port 12333 by default.
Node-based CTest can test compatible non-graphical binaries; a real browser
must verify graphical behavior. Browser-specific entry points, native Vulkan
ports, audio, threads, Manyfold embedding and automated browser testing are
not provided by this module.

For the separate SDL3 acceptance playground, run
`bash examples/glasshouse.sh /path/to/glasshouse` from the Feral checkout.
It creates a separate Git repository, not a Hyperverse migration. The full
SDK/build/browser matrix is still unverified. Enable the opt-in real compiler
test with `FERAL_TEST_BROWSER=1 bundle exec rspec spec/browser_release_spec.rb`.

### Generated content

Codegen creates `content/skills.rb` and `tools/generate_skills.rb` with explicit CMake inputs, outputs, host Ruby discovery and target dependencies. The starter Ruby DSL emits deterministic C++ headers in the build directory; its compiler accepts named `--input PATH` and `--output PATH` options and `--help`. Authored content and existing compiler calling conventions are preserved on repetition. Ruby DSL files are executable code and must be trusted.

Assets installs Manyfold and scaffolds a sample triangle mesh with an asset declaration. The generated CMake cooks the assets, links the typed index and embeds the bundle using an explicit producer dependency. Native embedding currently targets Linux/Android, not WASM. A game must integrate its asset pipeline with its Android entry point; generated Android integration remains unverified.

### Release engineering

Example manifest:

```json
{
  "schema": 1,
  "name": "example",
  "version": "0.1.0",
  "artifacts": [
    {"platform": "browser", "architecture": "wasm32", "source": "build/browser/browser-release/web", "format": "zip"}
  ]
}
```

Use an explicitly curated staging directory for ZIP creation. Existing ZIP,
DEB, APK, AppImage and tar.gz files can be collected without repackaging;
build those with native tools first. ZIP creation normalizes timestamps,
ordering and basic permissions. The output under build/releases/NAME/VERSION
contains archives, manifest.json and SHA256SUMS. Identical reruns are allowed;
changed content under the same version is rejected. Python 3.11+ is required.
This is release collection, not a package builder for every format.
Signing, SBOMs, publication, installer verification and compiler
reproducibility are not yet implemented. Nothing is uploaded automatically.

### Debian packaging

After installing the `deb` module, edit `packaging/debian/metadata.cmake` to set the version, maintainer, description and any extra dependencies. Commit those edits before continuing:

```sh
git add -- packaging/debian/metadata.cmake
git commit -m "Set Debian package metadata"
feral package
```

Packages are generated under `build/desktop/release/packages/` using CPack, dpkg and dpkg-dev. The primary executable is installed under /usr/bin in the package; runtime shared-library dependencies are inferred through dpkg-shlibdeps. Add project-specific licenses and runtime assets through CMake install rules with COMPONENT feral_runtime.

Without Feral:

```sh
cmake -S . -B build/release -DCMAKE_BUILD_TYPE=Release
cmake --build build/release --target deb
```

This is native Debian binary packaging, not source packaging or archive submission. Nothing is installed or published automatically.

### Command reference

Commands are prefixed with feral unless otherwise noted.

| Command | Purpose |
|---|---|
| bootstrap SCRIPT | Run a shell composition script transactionally inside a generated project |
| new NAME [--cpp\|--ruby\|--python\|--vue] [--destination PATH] | Bootstrap a new repository |
| status | Show resolved project and context |
| activate PROFILE | Persist local active context |
| explain COMMAND | Print equivalent explicit invocation for a lifecycle command |
| configure | Configure native tooling / resolve dependencies |
| build, test, run | Native lifecycle |
| cross-build | Docker Windows AMD64 Release build (requires windows-amd64 module) |
| clean | C++ build cleanup |
| coverage | Coverage report |
| format | Apply formatting and commit changes |
| format-check, lint | Non-mutating source checks |
| check | Language-specific checks and tests |
| package | Native C++ Debian package |
| release | Package prebuilt curated artifacts and write checksums |
| modules [--cpp\|--ruby\|--python\|--vue] | List available modules and recipes |
| module info NAME | Catalog details |
| module status [NAME] [--target TARGET] | Inspect project installation |
| module doctor [NAME] [--target TARGET] | Validate project installation |
| use NAME [--target TARGET] | Install a module or recipe |
| library NAME | Generate a static C++ library |
| dependency OWNER/REPO@REVISION | Add a FetchContent dependency |
| dependency audit | Validate catalog pins against latest upstream stable releases |
| dependency upgrade | Upgrade recognized installed native recipes |
| link TARGET DEPENDENCY | Link a target privately |
| codegen NAME [--target TARGET] | Create a Ruby generation pipeline |
| assets NAME [--target TARGET] | Create a Manyfold asset pipeline |
| quality strict | Alias for use quality |
| catch2 | Alias for use catch2 |
| docker | Alias for use docker |
| ci gitlab | Alias for use gitlab |

Project operations accept --project PATH and --configuration NAME where applicable. Project discovery walks upward from the working directory. Explicit options take precedence over FERAL_PROJECT and FERAL_CONFIGURATION, followed by project discovery and persisted activation.

For CI and scripts, feral_bare requires an absolute project path and explicit configuration, bypassing ambient Feral context:

```sh
feral_bare build --project /absolute/path/example/Feralfile --configuration release
```

Bare new requires an absolute --destination. Activation and transactional bootstrap are unavailable in bare mode. Bare mode isolates Feral context resolution, not the entire subprocess environment or toolchain.

### Git and idempotency

- Bootstrap initializes main and commits all generated files as one logical unit.
- Every project action checks for a clean Git working tree before execution, including builds and tests. Read-only inspection commands are exempt.
- Generators record exact file mutations, stage explicit literal file paths only, and commit each logical change with its README entry. No broad staging.
- Prerequisites are separate commits when independently installed. No unrelated capabilities in a single commit.
- Repeating an already satisfied generator should produce no file changes and no commit.
- Formatting and native lockfile resolution have their own commit boundaries.
- Conflicting configuration should fail rather than overwrite authored work.
- Local activation and build output are ignored. No automatic stash, push or repository-wide destructive rollback.

Use your normal Git identity. Commit your own work before invoking Feral actions. Do not edit files concurrently with Feral: its repository-local lock only coordinates cooperating operations, and recovery is limited to recorded file writes.

### ⚠ Native Git subprocess exception (architectural decision)

> [!IMPORTANT]
> **Do not add direct Git invocations outside `Feral::GitCommand`.**
> Prefer a maintained language-level wrapper for external tools unless its
> public API cannot express a required invariant. This is a deliberate,
> reviewed exception, not a blanket preference for shelling out.

Feral's Git operations require exact, path-scoped transaction semantics:

- Literal pathspec staging, path-limited commits (`git commit --only -- PATHS`),
  and index rollback for only those paths. Never stage or roll back unrelated work.
- Bootstrap's unconditional unrelated-history merge in a disposable repository,
  then `--ff-only --no-overwrite-ignore` integration in the original checkout.
  Git must refuse to replace ignored local files rather than silently accepting
  its default overwrite behavior.
- Distinct stdout/stderr and native exit codes (including `diff --quiet` exit 1),
  NUL-delimited path lists, and a verified repository root with child-only Git
  repository/index selectors cleared.

The public API of ruby-git 6.0.0 was evaluated: its
[merge facade](https://github.com/ruby-git/ruby-git/blob/v6.0.0/lib/git/repository/merging.rb)
accepts no-commit and no-ff but does not expose ff-only, overwrite protection,
or unrelated-history merging. Its
[commit facade](https://github.com/ruby-git/ruby-git/blob/v6.0.0/lib/git/repository/committing.rb)
does not expose path-limited commits, and its
[staging facade](https://github.com/ruby-git/ruby-git/blob/v6.0.0/lib/git/repository/staging.rb)
does not expose the global literal-pathspec option. The gem itself wraps the Git
executable. Depending on its private command/execution layer, or mixing two
backends with different path and environment handling, would break that stable
boundary without eliminating the native executable.

Instead, `GitCommand` is the only Ruby runtime adapter that invokes Git.
`GitRepository` owns higher-level transactional policy; bootstrap and the
dashboards use the same adapter. Shell installers may invoke Git before the gem
is installed, and user-authored shell composition scripts remain shell scripts.
No shell interpolation or process-wide environment mutation is used in the
adapter. Revisit this decision if a wrapper's stable public API can express
all the required invariants. Regression coverage is required before changing
the backend.

## Architecture and non-goals

Feral resolves command intent into an explicit invocation context, selects a native language adapter, and dispatches module installations through a registry. C++ generators use [Cast (CMake::AST)](https://github.com/meleneth/cast) for structural CMake editing and the CMake File API for evaluated target checks. The Feralfile is JSON metadata, not executable Ruby. Mutation transactions record generated paths and maintain README capability entries before committing.

Feral is not a replacement compiler, build system, package manager, IDE or game engine. Generated projects retain ordinary native manifests, build files and tools. Feral and Cast are generation-time dependencies only; optional capabilities may introduce native build dependencies such as Ruby or Manyfold.

### Installation details

The installer builds Cast (`cmake-ast`) and DAST from the immutable Git revisions
in Feral's Gemfile, builds Feral from the checkout's committed HEAD, then installs
all three packages through RubyGems. Published runtime dependencies are resolved
by RubyGems. The resulting `feral` and `feral_bare` executables are normal RubyGems
entry points in `~/.local/bin`. No shell functions, Bundler runtime or FERAL_HOME
are needed. If this directory is not on your distribution's PATH, choose an
existing user-writable PATH directory using `bash install.sh --bindir DIRECTORY`.

From the Feral checkout, update or reinstall (including when the development version has not changed):

```sh
git pull --ff-only
bash install.sh
```

To uninstall Feral's user-installed versions and their executable stubs:

```sh
gem uninstall feral --all --executables --install-dir "$(ruby -e 'puts Gem.user_dir')" --bindir "$HOME/.local/bin"
```

Use the same bin directory supplied during installation. Cast and DAST are
independent gems and are intentionally left installed; remove them separately
only if no other projects depend on them. No gem is published by the installer.
There is no automatic push or system-wide installation.

For development of Feral itself, use `bundle install` and
`bundle exec rspec` in its checkout. Bundler is also required for Ruby project operations that invoke it, not for ordinary use of the installed Feral command.

### Development and limitations

```sh
bundle install
bundle exec rake
```

The development Gemfile pins Cast to a specific revision. RSpec and SimpleCov are included. A Debian-based Dockerfile and GitLab CI configuration are provided; GitHub Actions are not used.

The repository contains regression and acceptance tests, but the current full suite and downstream integration matrix have not been verified. In particular, browser graphical acceptance, Android device execution, release signing, graphical desktop scaffolds, Zsh integration, multi-language components, module migration/repair, coverage thresholds and fully pinned build environments remain unfinished. Generated Docker and CI files preserve authored edits and may need additional tools for optional capabilities. External-tool mutation tracking does not yet support arbitrary deletions or renames.

#### Dockerfile source tooling

Feral uses the pinned [DAST](https://github.com/meleneth/dast) Ruby gem for Dockerfile source access. Existing authored Dockerfiles are preserved by `feral docker`. Ruby callers can use `ProjectEditor#docker_document` to inspect iterable DAST stages and instructions, and `docker_base_image(stage, image)` or `docker_user(stage, identity)` for transactional surgical edits. Stage selectors are names or zero-based integer indexes. USER edits require exactly one explicit editable USER in the selected stage; missing or ambiguous matches raise. The same operations are available through `feral docker stages` (JSON Lines, one record per stage), `feral docker base-image STAGE IMAGE`, and `feral docker user STAGE IDENTITY`. Numeric CLI selectors are zero-based indexes; other selectors are stage names. Inspection permits dirty worktrees; mutations require a clean worktree and currently support C++ projects. Unsupported token syntax is reported as null in inspection and rejected by mutations. Bare mode uses the existing explicit project/configuration options. Development installation configures a local DAST checkout alongside Cast.

Docker scaffolding uses `DAST.build` and existing-token mutations use `Document#edit`, sharing the same stage DSL. Generated RUN commands use single physical lines and CMD uses JSON exec form. Existing authored Dockerfiles are not reformatted. The CLI USER edit retains its strict existing-instruction requirement.

#### Portable C++ dependencies

`Feral::CppProject` emits a Cast CMake document. Set
`-DFERAL_DEPENDENCIES=AUTO` (the default), `SYSTEM` or `SOURCE` in a
fresh build directory. SYSTEM fails if the compatible config or expected
target is missing. AUTO falls back to pinned FetchContent declarations.
SOURCE skips installed package discovery. The editor's EnTT, SML, eventpp,
JSON and fmt recipes also use this switch. Other editor recipes retain
their existing policies.

```ruby
files = Feral::CppProject.build("example") do
  dependency :sml
  dependency :catch2
  docker install: [:catch2]
  source "test.cpp", <<~CPP
    #include <boost/sml.hpp>
    #include <catch2/catch_test_macros.hpp>
    TEST_CASE("sample") { REQUIRE(true); }
  CPP
  executable :tests, sources: ["test.cpp"], links: ["sml::sml", "Catch2::Catch2WithMain"]
  test :sample, target: :tests
end
```

The optional DAST Dockerfile installs the selected Debian packages before
COPY. Only request packages available in the chosen build environment.
The dependency catalog carries discovery, source and Debian names separately.
Headers use a SYSTEM include via an imported interface target. The catalog's
installed_target maps alternate config exports to the target used by consumers.

The `ozz`, `tracy` and `manyfold` dependencies are also available through
CppProject. Link `ozz_animation` and `Tracy::TracyClient` as needed.
Manyfold supplies CMake commands without a link target. The editor's
`feral use tracy` module remains opt-in and requires a separate
`TracyLocal::Client` with localhost-only, no-broadcast and no-system-tracing
options. In AUTO it builds that variant from the pin if unavailable.
The Debian package names are `libozz-animation-dev`, `libtracy-dev` and
`manyfold-dev`. Only select these for Docker installation where supplied.

#### Ecosystem verification

Run the [Codex matrix verification task](tasks/matrix-verify.md) on a
workstation with the actual SDKs. It requires exit-code-based results and
keeps full logs on disk rather than passing them through the model.
