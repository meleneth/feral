require "spec_helper"

RSpec.describe Feral::Context do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      example.run
    end
  end

  it "discovers projects upward and resolves explicit overrides before ambient state" do
    project = Feral::Project.new(File.join(@root, "Feralfile"))
    project.activate("release")
    resolver = described_class::AmbientResolver.new(cwd: File.join(@root, "src"), env: {})
    expect(resolver.resolve("build", {}).configuration).to eq("release")
    expect(resolver.resolve("build", {configuration: "debug"}).configuration).to eq("debug")
  end

  it "does not fall back to persisted context in bare mode" do
    resolver = described_class::ExplicitResolver.new
    path = File.join(@root, "Feralfile")
    expect { resolver.resolve("build", {project: path}) }.to raise_error(Feral::Error)
    expect(resolver.resolve("build", {project: path, configuration: "debug"}).bare_argv)
      .to eq(["feral_bare", "build", "--project", path, "--configuration", "debug"])
  end

  it "does not overwrite existing projects" do
    expect { Feral::Generator.new.create("demo", @root) }.to raise_error(Feral::Error)
  end
end
