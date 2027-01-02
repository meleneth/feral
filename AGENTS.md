# Feral UI style contract

All Feral application chrome uses dark-mode Lospec500, exclusively. The canonical 42 colors are defined in lib/feral/dashboard_theme.rb, matching Fairlanes' presentation palette and https://lospec.com/palette-list/lospec500.

Use semantic foreground/background roles through DashboardTheme. Do not introduce widget-local RGB values, alternative palettes, ANSI named colors or reverse-video selection. Use palette index 0 for the application background, explicit palette colors for text, borders, focus and selection. Honor NO_COLOR and noninteractive output. Native subprocess output is not Feral application chrome.

Keep screen navigation at the application shell; each screen owns its widget state and presentation. Add regression coverage for theme changes. Do not trigger GitHub CI; use GitLab CI and local tests.


# Native tooling and CLI contract

Native build-system targets are authoritative. Feral is optional maintainer tooling; generated projects must not require Feral or an extra language runtime to orchestrate standard native build, test, coverage, formatting or lint tasks. Prefer existing native tools and declarative build capabilities over generated bespoke driver programs.

Every standalone CLI must use a real argument parser (Ruby OptionParser, Python argparse, or equivalent), expose useful -h/--help without requiring project state, describe all parameters, validate input, and provide named options for paths, configuration and other non-obvious inputs. No undocumented positional argument protocols. Add regression tests for CLI help and native standalone use. Do not introduce copies of shared orchestration code into consumers when the native tooling can express the operation.

Errors must report the offending input, dependency, file, target or operation and its observed value. For set validation, identify missing, duplicate and unexpected members separately, with locations where available; for mismatches, report expected and actual values. Preserve underlying tool diagnostics and add actionable context. Regression-test diagnostic content, not just nonzero exit status.

# Dependency and native baseline contract

Generated C++ projects require CMake 3.31.6 or newer. Keep native dependency release pins in DependencyVersions; all generation paths must consume the same pins. Before publishing dependency changes, verify latest stable upstream releases (not prereleases) using the explicit dependency audit. Immutable internal commit pins and intentionally lower system-package compatibility floors must be documented. Do not resolve moving versions during ordinary generation. SDL3 and SDL_ttf must both prefer compatible installed packages; SYSTEM must fail instead of fetching, and SOURCE must use pinned sources. Regression-test provider selection and exact prior recipe migrations.

# New-repository starter contract

For a new downstream project, initialize a clean Git repository with a committed README.md and bootstrap.sh. The README's **first line** must be `feral bootstrap bootstrap.sh` (inline code is fine), followed by the project's description. Put ordinary Feral CLI commands in bootstrap.sh, not a Ruby manifest and not copied transactional Git scaffolding. Define the project's libraries, links, DSL/codegen and tooling before installing authored content. The `feral bootstrap bootstrap.sh` command owns isolated generation, merge, cleanup and validation; it never pushes. Generated projects retain their native build and test entry points. Use the disposable `FERAL_BOOTSTRAP_SOURCE` snapshot for committed seed files and commit any authored generated files before the shell script exits. Do not mutate the original checkout from the script.

# 🚨 External command wrappers — mandatory architectural policy

Use maintained language-level wrappers when they expose the required semantics. Do not shell out just because an executable exists. Any exception must identify the exact missing public API, constrain invocations to a single adapter, record the decision prominently in README.md and add regression coverage for the invariant. Reevaluate on relevant wrapper releases. Native Git is such an exception: see the README decision and GitCommand. No direct Ruby runtime Git subprocess calls outside GitCommand; GitRepository owns transaction policy, and bootstrap/dashboard code shares the adapter. Do not use private gem APIs or mix backends to evade this rule. Native shell installers and user-authored bootstrap shell scripts are intentionally shell-based.
