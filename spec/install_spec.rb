require "spec_helper"
require "open3"
require "fileutils"
require "bundler"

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
      end
    GEMSPEC
    executables.each do |exe|
      path = File.join(directory, "exe", exe)
      File.write(path, "#!/usr/bin/env ruby\nabort 'expected modules' unless ARGV == ['modules']\nputs Dir.pwd\n")
      File.chmod(0o755, path)
    end
    commit(directory)
  end

  it "builds pinned Git dependencies, installs real gems, and reinstalls without modifying the checkout" do
    Dir.mktmpdir("feral-install-") do |tmp|
      cast = File.join(tmp, "cast")
      dast = File.join(tmp, "dast")
      source = File.join(tmp, "feral")
      cast_ref = gem_fixture(cast, "cmake-ast")
      dast_ref = gem_fixture(dast, "dast")
      gem_fixture(source, "feral", executables: %w[feral feral_bare], dependencies: %w[cmake-ast dast])
      FileUtils.cp(File.expand_path("../install.sh", __dir__), source)
      File.write(File.join(source, "Gemfile"), <<~GEMFILE)
        source "https://rubygems.org"
        gem "cmake-ast", git: "https://github.com/meleneth/cast.git", ref: "#{cast_ref}"
        gem "dast", git: "https://github.com/meleneth/dast.git", ref: "#{dast_ref}"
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
        "GIT_CONFIG_COUNT" => "2",
        "GIT_CONFIG_KEY_0" => "url.file://#{cast}.insteadOf",
        "GIT_CONFIG_VALUE_0" => "https://github.com/meleneth/cast.git",
        "GIT_CONFIG_KEY_1" => "url.file://#{dast}.insteadOf",
        "GIT_CONFIG_VALUE_1" => "https://github.com/meleneth/dast.git",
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
        output, status = Open3.capture2e(env, "ruby", "-e", 'puts %w[cmake-ast dast feral].map { |name| Gem::Specification.find_by_name(name).version }')
        expect(status.success?).to be(true), output
        expect(output.lines.map(&:strip)).to eq(%w[0.1.0 0.1.0 0.1.0])
      end
      expect(git(source, "rev-parse", "HEAD")).to eq(revision)
      expect(git(source, "status", "--porcelain")).to eq("")
    end
  end
end
