require "spec_helper"

RSpec.describe "CLI clean-tree gate" do
  it "rejects every action before dispatch, including bare mode, but permits inspection" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      File.write(File.join(root, "untracked.txt"), "user work")
      actions = Feral::CLI::COMMANDS.reject { |command| command == "status" }.map { |command| [command] }
      actions += [["activate", "release"], ["library", "simulation"], ["use", "coverage"]]
      actions.each do |argv|
        err = StringIO.new
        expect(Feral::CLI.run(argv, program: "feral", cwd: root, env: {}, err: err, out: StringIO.new)).to eq(1)
        expect(err.string).to include("commit or stash")
      end
      err = StringIO.new
      expect(Feral::CLI.run(["build", "--project", File.join(root, "Feralfile"), "--configuration", "debug"],
        program: "feral_bare", cwd: dir, env: {}, err: err)).to eq(1)
      expect(err.string).to include("commit or stash")
      %w[status explain].each do |command|
        args = command == "explain" ? [command, "build"] : [command]
        expect(Feral::CLI.run(args, program: "feral", cwd: root, env: {}, out: StringIO.new)).to eq(0)
      end
      expect(File.read(File.join(root, "untracked.txt"))).to eq("user work")
    end
  end

  it "requires explicit regular-file staging paths and rejects directory selectors" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      repo = Feral::GitRepository.new(root)
      expect { repo.commit("Bad") }.to raise_error(ArgumentError)
      %w[. src ../outside].each do |path|
        expect { repo.commit("Bad", paths: [path]) }.to raise_error(Feral::Error)
      end
    end
  end
end
