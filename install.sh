#!/usr/bin/env bash
set -euo pipefail

die() { printf '%s\n' "$*" >&2; exit 1; }
usage() { printf '%s\n' "Usage: bash install.sh [--bindir DIRECTORY]" ; }

bindir="$HOME/.local/bin"
case "${1:-}" in
  "") ;;
  --bindir) [[ $# -eq 2 && -n "$2" ]] || die "$(usage)"; bindir="$2" ;;
  -h|--help) usage; exit 0 ;;
  *) die "$(usage)" ;;
esac

for tool in ruby git tar; do
  command -v "$tool" >/dev/null || die "Required command not found: $tool"
done
ruby -e 'abort "Feral requires Ruby 4.x; found Ruby #{RUBY_VERSION} (#{RbConfig.ruby})" unless RUBY_VERSION.split(".").first == "4"'
ruby -S gem --version >/dev/null
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
[[ "$(git -C "$root" rev-parse --show-toplevel)" == "$root" ]] ||
  die "Run install.sh from the Feral source checkout."

scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p -- "$scratch/feral" "$scratch/packages"

# Install the committed revision, not an accidentally modified worktree.
revision="$(git -C "$root" rev-parse HEAD)"
git -C "$root" archive "$revision" | tar -x -C "$scratch/feral"
printf 'Building Feral revision %s\n' "$revision"

# Gemfile owns source pins; feral.gemspec owns the expected Git-only runtime
# prerequisites. No second list of prerequisite names in the installer.
FERAL_INSTALL_SOURCE="$scratch/feral" ruby -I "$scratch/feral/lib" -rferal/install_dependencies -e '
  begin
    Feral::InstallDependencies.new(source: ENV.fetch("FERAL_INSTALL_SOURCE")).write_plan(out: $stdout)
  rescue Feral::InstallDependencies::Error => error
    abort error.message
  end
' > "$scratch/dependencies"

# Build all pinned prerequisites before changing the user's installed gems.
declare -a packages=()
while IFS=$'\t' read -r name url ref; do
  checkout="$scratch/$name"
  printf 'Building Git prerequisite %s from %s at %s\n' "$name" "$url" "$ref"
  git init --quiet "$checkout" || die "Cannot initialize checkout for $name at $checkout"
  git -C "$checkout" fetch --quiet --depth 1 "$url" "$ref" ||
    die "Cannot fetch Git prerequisite $name from $url at $ref"
  git -C "$checkout" checkout --quiet --detach FETCH_HEAD ||
    die "Cannot check out $name from $url at $ref"
  actual_ref="$(git -C "$checkout" rev-parse HEAD)"
  [[ "$actual_ref" == "$ref" ]] ||
    die "Wrong revision for $name from $url: expected $ref, got $actual_ref"
  package="$scratch/packages/$name.gem"
  (cd "$checkout"; ruby -S gem build "$name.gemspec" --output "$package") ||
    die "Cannot build $name gem from $url at $ref"
  packages+=("$package")
done < "$scratch/dependencies"

feral_package="$scratch/packages/feral.gem"
(cd "$scratch/feral"; ruby -S gem build feral.gemspec --output "$feral_package") ||
  die "Cannot build Feral gem from committed revision $revision"

# Verify the exact package set, names and Feral runtime version requirements
# before installing anything.
FERAL_INSTALL_SOURCE="$scratch/feral" FERAL_INSTALL_PACKAGES="$scratch/packages" \
  ruby -I "$scratch/feral/lib" -rferal/install_dependencies -e '
    begin
      Feral::InstallDependencies.new(source: ENV.fetch("FERAL_INSTALL_SOURCE")).verify_packages(directory: ENV.fetch("FERAL_INSTALL_PACKAGES"))
    rescue Feral::InstallDependencies::Error => error
      abort error.message
    end
  '

mkdir -p -- "$bindir"
bindir="$(cd -- "$bindir" && pwd -P)"
# Real RubyGems installations and its standard executable stubs. No sudo,
# Bundler runtime, shell function, executable wrapper or FERAL_HOME.
for package in "${packages[@]}" "$feral_package"; do
  ruby -S gem install --user-install --bindir "$bindir" --no-document "$package" ||
    die "RubyGems failed to install $package"
done

# Smoke-test the actual installed commands outside the source checkout.
(cd "$scratch"; "$bindir/feral" modules >/dev/null; "$bindir/feral_bare" modules >/dev/null)
printf '\nInstalled Feral in %s\n' "$bindir"
printf 'RubyGems user directory: %s\n' "$(ruby -e 'puts Gem.user_dir')"
case ":$PATH:" in
  *":$bindir:"*) ;;
  *) printf 'Note: %s is not on PATH. Use the absolute executable path or add this standard bin directory to PATH.\n' "$bindir" >&2 ;;
esac
