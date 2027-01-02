require "spec_helper"
require "open3"

RSpec.describe "Transactional bootstrap" do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = File.join(dir, "demo")
      FileUtils.mkdir_p(@root)
      @repo = Feral::GitRepository.new(@root)
      @repo.init
      File.write(File.join(@root, "README.md"), "feral bootstrap bootstrap.sh\n\n# Demo\n\nAuthored description.\n")
      example.run
    end
  end

  def git(*args)
    output, status = Open3.capture2e("git", "-C", @root, *args)
    expect(status.success?).to be true, output
    output
  end

  def starter(script, extra = {})
    File.write(File.join(@root, "bootstrap.sh"), script)
    extra.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(@root, path)))
      File.write(File.join(@root, path), content)
    end
    @repo.commit("Initialize starter", paths: %w[README.md bootstrap.sh] + extra.keys)
    git("rev-parse", "HEAD").strip
  end

  def bootstrap(*args)
    @out, @err = StringIO.new, StringIO.new
    Feral::CLI.run(["bootstrap", *args], cwd: @root, out: @out, err: @err)
  end

  def expect_unchanged(head)
    expect(git("rev-parse", "HEAD").strip).to eq(head)
    expect(git("status", "--porcelain=v1", "--untracked-files=all")).to be_empty
    expect(File.exist?(File.join(@root, "Feralfile"))).to be false
  end

  it "shows help without project discovery" do
    output = StringIO.new
    expect(Feral::CLI.run(%w[bootstrap --help], cwd: @root, out: output)).to eq(0)
    expect(output.string).to include("bootstrap SCRIPT", "isolated")
  end

  it "preserves the initial README, composes ordinary Feral commands, and retains merge parents" do
    head = starter(<<~SH, "seed.txt" => "starter data\n")
      #!/usr/bin/env bash
      test "$(cat "$FERAL_BOOTSTRAP_SOURCE/seed.txt")" = "starter data"
      feral library simulation
      feral link demo simulation
      feral codegen skills --target simulation
    SH
    expect(bootstrap("bootstrap.sh")).to eq(0), @err.string
    expect(File.read(File.join(@root, "README.md")).lines.first).to eq("feral bootstrap bootstrap.sh\n")
    expect(File.read(File.join(@root, "README.md"))).to include("Authored description.", "feral:capabilities:start")
    expect(File.file?(File.join(@root, "content/skills.rb"))).to be true
    expect(git("log", "--format=%s")).to include("Add library simulation", "Link demo to simulation", "Add skills Ruby generation pipeline")
    parents = git("rev-list", "--parents", "-n", "1", "HEAD").split
    expect(parents.length).to eq(3)
    expect(parents[1]).to eq(head)
    @repo.assert_clean!
    integrated = git("rev-parse", "HEAD").strip
    expect(bootstrap("bootstrap.sh")).to eq(1)
    expect(@err.string).to include("already bootstrapped")
    expect(git("rev-parse", "HEAD").strip).to eq(integrated)
  end

  it "leaves the starter unchanged and disposes of temporary generation after a failing command" do
    head = starter(<<~SH)
      printf 'TEMP=%s\n' "$PWD"
      feral library simulation
      exit 17
    SH
    expect(bootstrap("bootstrap.sh")).to eq(1)
    expect(@err.string).to include("exit 17", "bootstrap.sh")
    temp = @out.string.lines.find { |line| line.start_with?("TEMP=") }.delete_prefix("TEMP=").strip
    expect(File.exist?(temp)).to be false
    expect_unchanged(head)
  end

  it "refuses uncommitted generated content instead of silently dropping it" do
    head = starter("printf 'uncommitted\\n' > extra.txt\n")
    expect(bootstrap("bootstrap.sh")).to eq(1)
    expect(@err.string).to include("not clean", "extra.txt")
    expect_unchanged(head)
  end

  it "rejects generated path collisions, including file/directory conflicts" do
    head = starter("feral library simulation\n", "src" => "authored file\n")
    expect(bootstrap("bootstrap.sh")).to eq(1)
    expect(@err.string).to include("unexpected generated path overlaps", "src / src/main.cpp")
    expect(File.read(File.join(@root, "src"))).to eq("authored file\n")
    expect_unchanged(head)
  end

  it "refuses a dirty starter before running anything" do
    head = starter("exit 99\n")
    File.write(File.join(@root, "untracked"), "user work\n")
    expect(bootstrap("bootstrap.sh")).to eq(1)
    expect(@err.string).to include("not clean", "untracked")
    expect(@err.string).not_to include("exit 99")
    expect(git("rev-parse", "HEAD").strip).to eq(head)
    expect(File.read(File.join(@root, "untracked"))).to eq("user work\n")
  end

  it "never overwrites ignored files in the real checkout during final integration" do
    head = starter(":\n")
    File.open(File.join(@root, ".git/info/exclude"), "a") { |file| file.puts "src/main.cpp" }
    FileUtils.mkdir_p(File.join(@root, "src"))
    File.write(File.join(@root, "src/main.cpp"), "private local file\n")
    expect(bootstrap("bootstrap.sh")).to eq(1)
    expect(@err.string).to include("src/main.cpp")
    expect(File.read(File.join(@root, "src/main.cpp"))).to eq("private local file\n")
    expect_unchanged(head)
  end

  it "refuses an external script without running it" do
    head = starter("exit 99\n")
    expect(bootstrap("../elsewhere.sh")).to eq(1)
    expect(@err.string).to include("inside the checkout")
    expect_unchanged(head)
  end
end
