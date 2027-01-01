require "spec_helper"
require "open3"
require "fileutils"
require "bundler"
require_relative "../lib/feral/install_dependencies"

RSpec.describe "Source installation" do
  def git(directory, *args)
    output, status = Open3.capture2e("git", "-C", directory, *args)
    raise output unless status.success?
    output.strip
  end

  def commit(directory)
    git(directory, "add", ".")
    git(directory, "commit", "--quiet", "-m", "fixture")
    git(directory, "rev-parse", "HEAD")
  end

  def gem_fixture(directory, name, executables: [], dependencies: [])
    FileUtils.mkdir_p(File.join(directory, "exe"))
    git(directory, "init", "--quiet")
    File.write(File.join(directory, "#{name}.gemspec"), <<~GEMSPEC)
      Gem::Specification.new do |s|
        s.name = #{name.inspect}
        s.version = "0.1.0"
        s.summary = "Installer fixture"
        s.authors = ["Feral Tests"]
        s.files = Dir["exe/*"]
        s.bindir = "exe"
        s.executables = #{executables.inspect}
        #{dependencies.map { |dep| "s.add_dependency #{dep.inspect}, '= 0.1.0'" }.join("\n  ")}
        s.metadata["feral_git_dependencies"] = #{dependencies.join(",").inspect} if s.name == "feral"
      end
    GEMSPEC
    executables.each do |exe|
      path = File.join(directory, "exe", exe)
      File.write(path, "#!/usr/bin/env ruby\nabort 'expected modules' unless ARGV == ['modules']\nputs Dir.pwd\n")
      File.chmod(0o755, path)
    end
    commit(directory)
  end

  it "plans the actual committed catalog, including Gast without a second installer allowlist" do
    plan = Feral::InstallDependencies.new(source: File.expand_path("..", __dir__))
    expect(plan.pins.map(&:name)).to include("cmake-ast", "dast", "gast")
    expect(plan.pins.map(&:name).uniq).to eq(plan.pins.map(&:name))
    expect(plan.pins.map(&:revision)).to all(match(/\A[0-9a-f]{40}\z/))
  end

  it "identifies each missing, duplicate, unexpected and invalid pin by name and line" do
    Dir.mktmpdir do |tmp|
      gem_fixture(tmp, "feral", dependencies: %w[cmake-ast dast gast])
      sha = "a" * 40
      File.write(File.join(tmp, "Gemfile"), <<~GEMFILE)
        source "https://rubygems.org"
        gem "cmake-ast", git: "https://github.com/meleneth/cast.git", ref: "#{sha}"
        gem "cmake-ast", git: "https://github.com/meleneth/cast.git", ref: "#{sha}"
        gem "gast", git: "https://github.com/meleneth/gast.git", ref: "main"
        gem "unexpected", git: "https://github.com/meleneth/other.git", ref: "#{sha}"
      GEMFILE
      expect { Feral::InstallDependencies.new(source: tmp) }.to raise_error(Feral::InstallDependencies::Error) do |error|
        expect(error.message).to include("Gemfile", "missing Git pins: dast, gast",
          "duplicate Git pin cmake-ast: lines 2, 3", "unexpected Git pins: unexpected (line 5)",
          "line 4", "gast", "40-character commit SHA", "Expected from feral.gemspec", "Found Git pins")
      end
    end
  end

  it "identifies the missing or unexpected package names before installation" do
    plan = Feral::InstallDependencies.new(source: File.expand_path("..", __dir__))
    Dir.mktmpdir do |tmp|
      File.write(File.join(tmp, "rogue.gem"), "")
      expect { plan.verify_packages(directory: tmp) }.to raise_error(Feral::InstallDependencies::Error) do |error|
        expect(error.message).to include("missing gem packages:", "feral.gem", "gast.gem", "unexpected gem packages: rogue.gem")
      end
    end
  end

  it "builds pinned Git dependencies, installs real gems, and reinstalls without modifying the checkout" do
    Dir.mktmpdir("feral-install-") do |tmp|
      cast = File.join(tmp, "cast")
      dast = File.join(tmp, "dast")
      gast = File.join(tmp, "gast")
      source = File.join(tmp, "feral")
      cast_ref = gem_fixture(cast, "cmake-ast")
      dast_ref = gem_fixture(dast, "dast")
      gast_ref = gem_fixture(gast, "gast")
      gem_fixture(source, "feral", executables: %w[feral feral_bare], dependencies: %w[cmake-ast dast gast])
      FileUtils.cp(File.expand_path("../install.sh", __dir__), source)
      FileUtils.mkdir_p(File.join(source, "lib/feral"))
      FileUtils.cp(File.expand_path("../lib/feral/install_dependencies.rb", __dir__), File.join(source, "lib/feral"))
      File.write(File.join(source, "Gemfile"), <<~GEMFILE)
        source "https://rubygems.org"
        gem "cmake-ast", git: "https://github.com/meleneth/cast.git", ref: "#{cast_ref}"
        gem "dast", git: "https://github.com/meleneth/dast.git", ref: "#{dast_ref}"
        gem "gast", git: "https://github.com/meleneth/gast.git", ref: "#{gast_ref}"
        gemspec
      GEMFILE
      revision = commit(source)
      # The installer must fetch the pin even when the remote HEAD moves.
      File.write(File.join(cast, "cmake-ast.gemspec"), "abort 'unpinned HEAD must not be built'\n")
      commit(cast)
      home = File.join(tmp, "home")
      FileUtils.mkdir_p(home)
      bin = File.join(home, ".local", "bin")
      env = {
        "HOME" => home,
        "XDG_DATA_HOME" => File.join(home, ".local", "share"),
        "GEM_HOME" => nil, "GEM_PATH" => nil,
        "GIT_CONFIG_COUNT" => "3",
        "GIT_CONFIG_KEY_0" => "url.file://#{cast}.insteadOf",
        "GIT_CONFIG_VALUE_0" => "https://github.com/meleneth/cast.git",
        "GIT_CONFIG_KEY_1" => "url.file://#{dast}.insteadOf",
        "GIT_CONFIG_VALUE_1" => "https://github.com/meleneth/dast.git",
        "GIT_CONFIG_KEY_2" => "url.file://#{gast}.insteadOf",
        "GIT_CONFIG_VALUE_2" => "https://github.com/meleneth/gast.git",
        "PATH" => "#{bin}:#{ENV.fetch("PATH")}"
      }
      Bundler.with_unbundled_env do
        2.times do
          output, status = Open3.capture2e(env, "bash", File.join(source, "install.sh"), chdir: tmp)
          expect(status.success?).to be(true), output
        end
        %w[feral feral_bare].each do |name|
          output, status = Open3.capture2e(env, name, "modules", chdir: tmp)
          expect(status.success?).to be(true), output
          expect(output.strip).to eq(tmp)
        end
        output, status = Open3.capture2e(env, "ruby", "-e", 'puts %w[cmake-ast dast gast feral].map { |name| Gem::Specification.find_by_name(name).version }')
        expect(status.success?).to be(true), output
        expect(output.lines.map(&:strip)).to eq(%w[0.1.0 0.1.0 0.1.0 0.1.0])
      end
      expect(git(source, "rev-parse", "HEAD")).to eq(revision)
      expect(git(source, "status", "--porcelain")).to eq("")
    end
  end
end
