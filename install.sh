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
ruby -e 'abort "Feral requires Ruby 4.x" unless RUBY_VERSION.split(".").first == "4"'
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

# The Gemfile remains the single source of truth for unpublished Git pins.
# Reject non-literal or floating refs instead of silently installing from main.
ruby - "$scratch/feral/Gemfile" > "$scratch/dependencies" <<'RUBY'
pins = File.readlines(ARGV.fetch(0), chomp: true).filter_map do |line|
  next unless line.match?(/\Agem\s+.*\bgit:/)
  match = line.match(/\Agem "([a-zA-Z0-9_-]+)", git: "(https:\/\/github\.com\/[a-zA-Z0-9_.-]+\/[a-zA-Z0-9_.-]+\.git)", ref: "([0-9a-f]{40})"\s*\z/)
  abort "Unsupported Git dependency declaration: #{line}" unless match
  match.captures
end
abort "Missing or duplicate Feral Git dependencies" unless pins.map(&:first).sort == %w[cmake-ast dast]
pins.each { |pin| puts pin.join("\t") }
RUBY

# Build all three packages before changing the user's installed gems.
declare -a packages=()
while IFS=$'\t' read -r name url ref; do
  checkout="$scratch/$name"
  git init --quiet "$checkout"
  git -C "$checkout" fetch --quiet --depth 1 "$url" "$ref"
  git -C "$checkout" checkout --quiet --detach FETCH_HEAD
  [[ "$(git -C "$checkout" rev-parse HEAD)" == "$ref" ]] ||
    die "Wrong revision fetched for $name"
  package="$scratch/packages/$name.gem"
  (cd "$checkout"; ruby -S gem build "$name.gemspec" --output "$package")
  packages+=("$package")
done < "$scratch/dependencies"

feral_package="$scratch/packages/feral.gem"
(cd "$scratch/feral"; ruby -S gem build feral.gemspec --output "$feral_package")

# Verify package identity and exact dependency versions before installation.
ruby -r rubygems/package - "$feral_package" "${packages[@]}" <<'RUBY'
feral = Gem::Package.new(ARGV.shift).spec
abort "Expected a Feral gem" unless feral.name == "feral"
packages = ARGV.map { |path| Gem::Package.new(path).spec }
abort "Unexpected prerequisite packages" unless packages.map(&:name).sort == %w[cmake-ast dast]
packages.each do |spec|
  dependency = feral.runtime_dependencies.find { |item| item.name == spec.name }
  abort "Incompatible #{spec.name} version #{spec.version}" unless dependency&.match?(spec.name, spec.version)
end
RUBY

mkdir -p -- "$bindir"
bindir="$(cd -- "$bindir" && pwd -P)"
# Real RubyGems installations and its standard executable stubs. No sudo,
# Bundler runtime, shell function, executable wrapper or FERAL_HOME.
for package in "${packages[@]}" "$feral_package"; do
  ruby -S gem install --user-install --bindir "$bindir" --no-document "$package"
done

# Smoke-test the actual installed commands outside the source checkout.
(cd "$scratch"; "$bindir/feral" modules >/dev/null; "$bindir/feral_bare" modules >/dev/null)
printf '\nInstalled Feral in %s\n' "$bindir"
printf 'RubyGems user directory: %s\n' "$(ruby -e 'puts Gem.user_dir')"
case ":$PATH:" in
  *":$bindir:"*) ;;
  *) printf 'Note: %s is not on PATH. Use the absolute executable path or add this standard bin directory to PATH.\n' "$bindir" >&2 ;;
esac
