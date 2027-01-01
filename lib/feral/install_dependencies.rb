require "rubygems/package"

module Feral
  # Source-install preflight only. No dependency on Feral, Cast, DAST, GAST or
  # Bundler being installed; this runs from the archived source checkout.
  class InstallDependencies
    class Error < StandardError; end
    Pin = Struct.new(:name, :url, :revision, :line, keyword_init: true)
    PIN = /\A\s*gem\s+"([a-zA-Z0-9_-]+)",\s*git:\s*"(https:\/\/github\.com\/[a-zA-Z0-9_.-]+\/[a-zA-Z0-9_.-]+\.git)",\s*ref:\s*"([0-9a-f]{40})"\s*\z/
    METADATA = "feral_git_dependencies"

    attr_reader :pins

    def initialize(source:)
      @root = File.realpath(source)
      @gemspec_path = File.join(@root, "feral.gemspec")
      @gemfile_path = File.join(@root, "Gemfile")
      raise Error, "Missing Feral gemspec: #{@gemspec_path}" unless File.file?(@gemspec_path)
      raise Error, "Missing Gemfile for Git pins: #{@gemfile_path}" unless File.file?(@gemfile_path)
      @spec = Dir.chdir(@root) { Gem::Specification.load(@gemspec_path) }
      raise Error, "Could not load Feral gemspec: #{@gemspec_path}" unless @spec && @spec.name == "feral"
      expected = @spec.metadata[METADATA]&.split(",") || []
      if expected.empty? || expected.uniq != expected || expected.any? { |name| !name.match?(/\A[a-zA-Z0-9_-]+\z/) }
        raise Error, "Invalid #{METADATA} metadata in #{@gemspec_path}: #{expected.inspect}"
      end
      runtime_names = @spec.runtime_dependencies.map(&:name)
      absent = expected - runtime_names
      raise Error, "Git prerequisites are not declared as runtime gems: #{absent.join(', ')}" unless absent.empty?
      @pins = read_pins(expected).freeze
    end

    def write_plan(out:)
      pins.each { |pin| out.puts [pin.name, pin.url, pin.revision].join("\t") }
    end

    def verify_packages(directory:)
      expected = ["feral", *pins.map(&:name)]
      paths = Dir.glob(File.join(directory, "*.gem")).sort
      actual = paths.map { |path| File.basename(path, ".gem") }
      issues = []
      missing = expected - actual
      extra = actual - expected
      issues << "missing gem packages: #{missing.map { |name| "#{name}.gem" }.join(', ')}" unless missing.empty?
      issues << "unexpected gem packages: #{extra.map { |name| "#{name}.gem" }.join(', ')}" unless extra.empty?
      raise Error, "Invalid installer packages in #{directory}:\n  - #{issues.join("\n  - ")}" unless issues.empty?

      specs = paths.to_h do |path|
        name = File.basename(path, ".gem")
        begin
          spec = Gem::Package.new(path).spec
        rescue StandardError => error
          raise Error, "Cannot inspect #{path}: #{error.class}: #{error.message}"
        end
        raise Error, "Wrong gem in #{path}: expected #{name}, got #{spec.name} #{spec.version}" unless spec.name == name
        [name, spec]
      end
      feral = specs.fetch("feral")
      raise Error, "Wrong Feral package version: expected #{@spec.version}, got #{feral.version}" unless feral.version == @spec.version
      pins.each do |pin|
        spec = specs.fetch(pin.name)
        dependency = feral.runtime_dependencies.find { |item| item.name == pin.name }
        unless dependency&.match?(spec.name, spec.version)
          requirement = dependency ? dependency.requirement.to_s : "(not a runtime dependency)"
          issues << "#{pin.name}: expected #{requirement}, built #{spec.version} from #{pin.url} at #{pin.revision}"
        end
      end
      raise Error, "Invalid prerequisite versions:\n  - #{issues.join("\n  - ")}" unless issues.empty?
    end

    private

    def read_pins(expected)
      pins = []
      issues = []
      File.foreach(@gemfile_path).with_index(1) do |line, number|
        line = line.chomp
        next unless line.match?(/\A\s*gem\s+.*\bgit:/)
        match = PIN.match(line)
        unless match
          issues << "line #{number}: unsupported Git pin #{line.strip.inspect}; expected gem \"NAME\", git: \"https://github.com/OWNER/REPO.git\", ref: \"40-character commit SHA\""
          next
        end
        name, url, revision = match.captures
        pins << Pin.new(name: name, url: url, revision: revision, line: number).freeze
      end
      by_name = pins.group_by(&:name)
      missing = expected - by_name.keys
      extra = by_name.keys - expected
      issues << "missing Git pins: #{missing.join(', ')}" unless missing.empty?
      issues << "unexpected Git pins: #{extra.map { |name| "#{name} (line #{by_name.fetch(name).first.line})" }.join(', ')}" unless extra.empty?
      by_name.each do |name, entries|
        next if entries.one?
        issues << "duplicate Git pin #{name}: lines #{entries.map(&:line).join(', ')}"
      end
      unless issues.empty?
        raise Error, "Invalid Git dependencies in #{@gemfile_path}:\n  - #{issues.join("\n  - ")}\nExpected from feral.gemspec: #{expected.join(', ')}\nFound Git pins: #{by_name.keys.join(', ')}"
      end
      pins
    end
  end
end
