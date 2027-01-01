# Feral UI style contract

All Feral application chrome uses dark-mode Lospec500, exclusively. The canonical 42 colors are defined in lib/feral/dashboard_theme.rb, matching Fairlanes' presentation palette and https://lospec.com/palette-list/lospec500.

Use semantic foreground/background roles through DashboardTheme. Do not introduce widget-local RGB values, alternative palettes, ANSI named colors or reverse-video selection. Use palette index 0 for the application background, explicit palette colors for text, borders, focus and selection. Honor NO_COLOR and noninteractive output. Native subprocess output is not Feral application chrome.

Keep screen navigation at the application shell; each screen owns its widget state and presentation. Add regression coverage for theme changes. Do not trigger GitHub CI; use GitLab CI and local tests.


# Native tooling and CLI contract

Native build-system targets are authoritative. Feral is optional maintainer tooling; generated projects must not require Feral or an extra language runtime to orchestrate standard native build, test, coverage, formatting or lint tasks. Prefer existing native tools and declarative build capabilities over generated bespoke driver programs.

Every standalone CLI must use a real argument parser (Ruby OptionParser, Python argparse, or equivalent), expose useful -h/--help without requiring project state, describe all parameters, validate input, and provide named options for paths, configuration and other non-obvious inputs. No undocumented positional argument protocols. Add regression tests for CLI help and native standalone use. Do not introduce copies of shared orchestration code into consumers when the native tooling can express the operation.

Errors must report the offending input, dependency, file, target or operation and its observed value. For set validation, identify missing, duplicate and unexpected members separately, with locations where available; for mismatches, report expected and actual values. Preserve underlying tool diagnostics and add actionable context. Regression-test diagnostic content, not just nonzero exit status.
