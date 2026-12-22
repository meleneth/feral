# Codex task: verify the Feral ecosystem platform matrix

Run this task on Mel's Debian workstation, not an executor without the real
toolchains. Repositories normally live in ~/code. Read the current instructions
and README in each repository before selecting its checked-in build entry points.
Do not change the source, publish commits, invoke GitHub Actions, or mark any
untested platform as supported. macOS/iOS are deliberately deferred.

## Ground rules

- **Exit status is authoritative.** Do not feed successful build/test logs into
  the model, grep for "passed", or infer a result from console messages.
- Each row runs its own command or explicit short sequence using
  `bash -euo pipefail`. Capture stdout and stderr to a separate log per row.
  Preserve the actual exit code. Print only PASS/FAIL/BLOCKED, row name, exit
  code, elapsed seconds and log path. Check expected artifact existence/type
  with real executable assertions, not text matching.
- Continue after an individual failure. Inspect only a failing row's relevant
  bounded diagnostic excerpt if necessary. Never ingest all logs. Do not
  rerun failures just to obtain a green result.
- Make clean temporary clones of committed HEAD for standalone tests, including
  clones with Feralfile removed. Do not stash, clean or modify Mel's working
  checkouts. Record exact commit SHAs, compiler/SDK versions and tool availability.
- Explicitly label missing toolchains, repository access, browser automation,
  devices or maintainer metadata BLOCKED. Never turn a skipped test into PASS.
- Keep all logs and a machine-readable row inventory (TSV or JSON). Return a
  compact matrix and final totals. Exit nonzero if any required row failed or
  was blocked. Treat graphical runtime validation separately from compilation.

## Required rows

1. Feral: current pinned dependencies, full RSpec suite (`bundle exec rspec`).
   Run the real opt-in Docker acceptance cases separately:
   - `FERAL_TEST_WINDOWS_DOCKER=1 bundle exec rspec spec/windows_cross_build_spec.rb`
   - `FERAL_TEST_ANDROID_DOCKER=1 bundle exec rspec spec/android_spec.rb`
   - with activated Emscripten SDK:
     `FERAL_TEST_BROWSER=1 bundle exec rspec spec/browser_release_spec.rb`
   Confirm the opt-in prerequisites exist before executing. Skips are not
   evidence; use RSpec's structured JSON formatter when checking for skips.
2. Dependency libraries: Cast, DAST, Manyfold, Fryer; their documented test
   commands and native acceptance cases. Include other pinned first-party
   dependencies encountered by the actual build, not guessed test entry points.
3. Fairlanes, Hyperverse, Null Velocity, Vectorburn: for each clean temporary
   clone, validate native Debug and Release build, CTest or documented tests,
   Windows AMD64 Docker cross-build, and native standalone build with Feralfile
   absent. Run the checked-in script for Windows and verify PE32+ AMD64 machine
   type using a binary header assertion. Run module doctor/read-only inspection
   separately if Feral is installed; inspection is not a build.
4. Fairlanes: additionally build its native Android APK and assert a valid APK
   with expected arm64-v8a native content. Repeat x86-64 if supported by its
   checked-in driver. No Android adoption work for the other three games.
5. Glasshouse: generate a fresh independent repository by running
   `bash examples/glasshouse.sh /temporary/path/glasshouse` from Feral;
   commit SHA of Feral and generated repo must be recorded. If a separate
   Glasshouse checkout already exists, verify that as a separate row.
   Fresh clone without Feralfile:
   - Native configure, build and strict CTest.
   - Emscripten Debug and Release, independent build directories.
   - Verify index.html, index.js and index.wasm exist and have expected
     types; verify the WASM magic bytes; CTest via the SDK's Node emulator.
   - Package the curated browser directory, verify SHA256SUMS with
     `sha256sum -c SHA256SUMS` from the release directory.
   - Run packaging again and assert identical hashes.
   - Serve static output, use a real browser to verify canvas/render loop,
     capture JS errors as explicit test failure. If no automation can prove
     canvas changes, mark graphical runtime BLOCKED, not PASS.
   - Do not migrate Hyperverse to WASM.
6. Release packaging: run functional packaging specs and verify existing
   Debian, Windows ZIP and Android APK collection using explicitly curated
   artifacts if built. Do not confuse collection with native package creation.
   Verify output manifest, size and SHA-256 against actual bytes. If DEB
   maintainer metadata is absent, report DEB creation as BLOCKED.

## Status-only runner pattern

```bash
# Run from bash. Use a durable output directory outside your cloned repos.
set -euo pipefail
logdir="$(mktemp -d "$HOME/feral-matrix.XXXXXX")"
printf 'row\tstatus\texit\tseconds\tlog\n' > "$logdir/results.tsv"
run_row() {
    local name="$1"; shift
    local log="$logdir/$name.log" start=$SECONDS rc=0
    "$@" >"$log" 2>&1 || rc=$?
    local status=PASS
    if (( rc != 0 )); then status=FAIL; fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$status" "$rc" "$((SECONDS-start))" "$log" |
        tee -a "$logdir/results.tsv"
}
blocked_row() {
    local name="$1" reason="$2" log="$logdir/$1.log"
    printf '%s\n' "$reason" > "$log"
    printf '%s\tBLOCKED\t-\t0\t%s\n' "$name" "$log" | tee -a "$logdir/results.tsv"
}
# Example:
# run_row feral-rspec bash -euo pipefail -c 'cd "$1"; bundle exec rspec' _ "$feral"
# After all rows:
# awk -F '\t' 'NR > 1 && $2 != "PASS" { bad=1 } END { exit bad }' "$logdir/results.tsv"
```

Deliver the matrix (repo, platform, action, status, code, log), aggregate
PASS/FAIL/BLOCKED counts, and a short next-step list for failures. Keep native
runtime, browser runtime and device execution separate from builds.
