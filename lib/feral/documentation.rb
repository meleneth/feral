require_relative "dependency_versions"

module Feral
  module Documentation
    START = "<!-- feral:capabilities:start -->"
    FINISH = "<!-- feral:capabilities:end -->"

    def self.bootstrap(name, language)
      requirements = {
        "cpp" => "CMake #{DependencyVersions::CMAKE_MINIMUM}+, C++20 compiler, Git.",
        "ruby" => "Ruby 4, Bundler, Git. RSpec, SimpleCov and RuboCop are included.",
        "python" => "Python 3.11+, uv, Git. pytest, coverage, Ruff and mypy are included.",
        "vue" => "Node.js, pnpm, Git. Vue, Vite, TypeScript, Vitest, ESLint and Prettier are included."
      }.fetch(language)
      native = {
        "cpp" => ["cmake -S . -B build/native -DCMAKE_BUILD_TYPE=Debug", "cmake --build build/native", "ctest --test-dir build/native --output-on-failure", "./build/native/#{name}"],
        "ruby" => ["bundle install", "bundle exec rspec", "bundle exec ruby app.rb"],
        "python" => ["uv sync", "uv run pytest", "PYTHONPATH=src uv run python -m application"],
        "vue" => ["pnpm install", "pnpm run build", "pnpm run test"]
      }.fetch(language)
      commands = %w[configure build test run]
      commands += %w[coverage format format-check lint check] unless language == "cpp"
      "# #{name}\n\n## Development\n\n#{requirements}\n\n" +
        "Fresh-clone native build (Feral, Cast and DAST are not required):\n\n" +
        "~~~sh\n#{native.join("\n")}\n~~~\n\n" +
        "Optional Feral commands from the project root:\n\n" +
        "~~~sh\n#{commands.map { |command| "feral #{command}" }.join("\n")}\n~~~\n\n" +
        "Feral actions require a clean Git working tree. Generators commit each logical change; status and explain are read-only exceptions.\n\n" +
        "## Installed capabilities\n\n#{START}\n#{FINISH}\n"
    end

    def self.add(original, key, description, previous: nil)
      raise Error, "invalid documentation entry" if key.match?(/[\r\n<>]/) || description.match?(/[\r\n]/)
      # Encode keys so arbitrary target spellings cannot terminate HTML comments.
      marker = "<!-- feral:entry:#{key.unpack1('H*')} -->"
      entry = "#{marker}\n- #{description}\n"
      unless original.include?(START) || original.include?(FINISH)
        return original + "\n\n## Installed capabilities\n\n#{START}\n#{entry}#{FINISH}\n"
      end
      unless original.scan(START).length == 1 && original.scan(FINISH).length == 1 &&
             original.index(START) < original.index(FINISH)
        raise Error, "malformed Feral README section"
      end
      section = original[original.index(START)...original.index(FINISH)]
      if section.include?(marker)
        return original if section.include?(entry)
        previous_entry = "#{marker}\n- #{previous}\n" if previous
        if previous_entry && section.scan(previous_entry).length == 1
          return original.sub(previous_entry) { entry }
        end
        raise Error, "conflicting README entry for #{key}"
      end
      original.sub(FINISH) { entry + FINISH }
    end
  end
end
