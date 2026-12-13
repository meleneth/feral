require "spec_helper"

RSpec.describe "Docker CLI" do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      @editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(@root, "Feralfile")))
      @editor.docker
      @path = File.join(@root, "Dockerfile")
      example.run
    end
  end

  def invoke(*args)
    out = StringIO.new
    err = StringIO.new
    status = Feral::CLI.run(["docker", *args], program: "feral", cwd: @root, env: {}, out: out, err: err)
    [status, out.string, err.string]
  end

  def authored(source)
    File.binwrite(@path, source)
    Feral::GitRepository.new(@root).commit("Customize Dockerfile", paths: ["Dockerfile"])
  end

  it "lists every explicit user without choosing one on a dirty tree" do
    source = "FROM scratch AS build\nUSER root\nUSER nobody\n"
    File.binwrite(@path, source)
    status, out, = invoke("stages")
    expect(status).to eq(0)
    expect(JSON.parse(out)).to eq("index" => 0, "name" => "build", "image" => "scratch", "users" => %w[root nobody])
    expect(File.binread(@path)).to eq(source)
  end

  it "edits only selected tokens via named and numeric selectors" do
    source = "# custom\r\nFROM debian:12 AS build\r\nUSER root\r\n"
    authored(source)
    expect(invoke("base-image", "build", "debian:trixie").first).to eq(0)
    expect(invoke("user", "0", "1000:1000").first).to eq(0)
    expect(File.binread(@path)).to eq(source.sub("debian:12", "debian:trixie").sub("root", "1000:1000"))
  end

  it "returns a nonzero status for ambiguous edits and preserves bytes" do
    source = "FROM scratch\nUSER root\nUSER nobody\n"
    authored(source)
    status, _, err = invoke("user", "0", "1000")
    expect(status).to eq(1)
    expect(err).to include("found 2")
    expect(File.binread(@path)).to eq(source)
  end

  it "rejects mutations on dirty worktrees" do
    File.write(File.join(@root, "untracked.txt"), "work")
    status, _, err = invoke("base-image", "0", "scratch")
    expect(status).to eq(1)
    expect(err).to include("commit or stash")
  end
end
