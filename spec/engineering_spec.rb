require "spec_helper"
require "yaml"

RSpec.describe "Engineering policies" do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      @project = Feral::Project.new(File.join(@root, "Feralfile"))
      @editor = Feral::ProjectEditor.new(@project)
      example.run
    end
  end

  it "applies first-party quality to existing and later libraries idempotently" do
    @editor.library("simulation")
    @editor.quality
    @editor.library("presentation")
    path = File.join(@root, "CMakeLists.txt")
    before = File.binread(path)
    @editor.quality
    expect(File.binread(path)).to eq(before)
    doc = CMake::AST.parse(before)
    expect(doc.commands(:feral_quality).map { |c| c.arguments.first.raw }).to eq(%w[demo demo_smoke simulation presentation])
    expect(CMake::AST.parse_file(File.join(@root, "cmake/FeralQuality.cmake")).commands(:target_compile_options)).not_to be_empty
  end

  it "requires the quality module for sanitizer and lint profiles" do
    invocation = Feral::Invocation.new(project: @project, configuration: "desktop-asan", command: "build")
    expect(invocation.configure_options).to eq(["-DFERAL_SANITIZER=address", "-DFERAL_CLANG_TIDY=OFF"])
    expect { Feral::Lifecycle.new(invocation).configure }.to raise_error(Feral::Error, /quality strict/)
  end

  it "scaffolds Docker and GitLab files without overwriting authored edits" do
    @editor.docker
    @editor.ci
    path = File.join(@root, ".gitlab-ci.yml")
    original = File.read(path)
    data = YAML.safe_load(original)
    expect(data["desktop"]["parallel"]["matrix"].length).to eq(3)
    File.write(path, original + "# custom\n")
    Feral::GitRepository.new(@root).commit("Customize CI", paths: [".gitlab-ci.yml"])
    @editor.ci
    expect(File.read(path)).to end_with("# custom\n")
    expect(File.read(File.join(@root, "Dockerfile"))).to include("debian:bookworm")
    expect(File.exist?(File.join(@root, ".github"))).to be false
  end
end
