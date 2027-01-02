require "spec_helper"

RSpec.describe Feral::GitCommand do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = File.join(dir, "intended")
      @other = File.join(dir, "other")
      [@root, @other].each do |root|
        FileUtils.mkdir_p(root)
        repository = Feral::GitRepository.new(root)
        repository.init
        File.write(File.join(root, "README.md"), "starter\n")
        repository.commit("Starter", paths: ["README.md"])
      end
      example.run
    end
  end

  it "keeps output and native exit status distinct for ordinary differences" do
    command = described_class.new(@root)
    File.write(File.join(@root, "README.md"), "changed\n")
    result = command.capture("diff", "--quiet", "--exit-code")
    expect(result.success?).to be false
    expect(result.status.exitstatus).to eq(1)
    expect(result.stdout).to eq("")
    expect(result.stderr).to eq("")
  end

  it "clears ambient repository selectors even from per-invocation overrides" do
    poisoned = {
      "GIT_DIR" => File.join(@other, ".git"),
      "GIT_WORK_TREE" => @other,
      "GIT_INDEX_FILE" => File.join(@other, ".git/index"),
      "GIT_COMMON_DIR" => File.join(@other, ".git"),
      "GIT_OBJECT_DIRECTORY" => File.join(@other, ".git/objects")
    }
    command = described_class.new(@root, env: poisoned)
    expect(command.run("rev-parse", "--show-toplevel").strip).to eq(@root)
    expect(command.run("rev-parse", "--show-toplevel", env: poisoned).strip).to eq(@root)
    expect(poisoned["GIT_DIR"]).to eq(File.join(@other, ".git"))
    File.write(File.join(@root, "added.txt"), "intended edit")
    command.run("--literal-pathspecs", "add", "--", "added.txt", env: poisoned)
    expect(command.run("diff", "--cached", "--name-only", "-z").split("\0")).to eq(["added.txt"])
    expect(described_class.new(@other).run("diff", "--cached", "--name-only", "-z")).to eq("")
  end

  it "keeps path-scoped commits literal rather than interpreting glob metacharacters" do
    command = described_class.new(@root)
    File.write(File.join(@root, "literal[1].txt"), "intended")
    File.write(File.join(@root, "literal1.txt"), "unrelated")
    Feral::GitRepository.new(@root).commit("Literal path", paths: ["literal[1].txt"])
    expect(command.run("diff-tree", "--no-commit-id", "--name-only", "-r", "-z", "HEAD").split("\0")).to eq(["literal[1].txt"])
    expect(command.run("status", "--porcelain=v1", "--untracked-files=all")).to include("?? literal1.txt")
  end

  it "reports the attempted operation, repository and native exit status" do
    command = described_class.new(@root)
    expect { command.run("rev-parse", "--verify", "missing-ref") }.to raise_error(Feral::Error) do |error|
      expect(error.message).to include("rev-parse --verify missing-ref", @root, "exit 128")
    end
  end
end
