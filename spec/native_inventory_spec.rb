require "feral"
require "feral/native_inventory"
require "feral/native_interrogation"
require "tmpdir"

RSpec.describe Feral::NativeInventory do
  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      example.run
    end
  end

  it "inspects Ruby declarations without evaluating project code" do
    File.write(File.join(@root, "Gemfile"), <<~RUBY)
      raise "must not execute"
      gem "rack", "~> 3"
      group :test do
        gem("rspec")
      end
      gem ENV.fetch("GEM_NAME")
    RUBY
    expect(described_class::Ruby.new(@root).read.fetch("Gemfile")).to eq(
      ["gem: rack, ~> 3", "gem: rspec", "gem: <expression>"])
  end

  it "reads Python dependency groups and build requirements" do
    File.write(File.join(@root, "pyproject.toml"), <<~TOML)
      [project]
      dependencies = ["requests>=2"]
      [project.optional-dependencies]
      server = ["fastapi"]
      [dependency-groups]
      dev = ["pytest"]
      [build-system]
      requires = ["hatchling"]
    TOML
    expect(described_class::Python.new(@root).read).to eq(
      "project.dependencies"=>["requests>=2"], "optional: server"=>["fastapi"],
      "group: dev"=>["pytest"], "build-system.requires"=>["hatchling"])
  end

  it "preserves Vue dependency categories" do
    File.write(File.join(@root, "package.json"), JSON.generate(
      dependencies: {vue: "^3"}, devDependencies: {vite: "^6"}, scripts: {build: "vite build"}))
    result = described_class::Vue.new(@root).read
    expect(result.fetch("dependencies")).to eq(["vue: ^3"])
    expect(result.fetch("devDependencies")).to eq(["vite: ^6"])
    expect(result.fetch("scripts")).to eq(["build: vite build"])
  end
end

RSpec.describe Feral::NativeInterrogation do
  it "queries the local Python environment without requesting installation" do
    project = double(language: "python")
    runner = lambda do |*args|
      expect(args).to eq(%w[uv pip list --python .venv/bin/python --format json])
      ['[{"name":"pytest","version":"8.0"}]', "", double(success?: true)]
    end
    expect(described_class.run(project, runner: runner)).to eq(["pytest 8.0"])
  end

  it "rejects failed native commands" do
    project = double(language: "ruby")
    runner = ->(*) { ["stale", "bundle missing", double(success?: false)] }
    expect { described_class.run(project, runner: runner) }.to raise_error(Feral::Error, /bundle missing/)
  end
end
