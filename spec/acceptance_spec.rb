require "spec_helper"
require "open3"

RSpec.describe "Generated desktop project" do
  it "creates, configures, builds, tests and runs a project" do
    Dir.mktmpdir do |dir|
      root = File.join(dir, "demo")
      out, err = StringIO.new, StringIO.new
      expect(Feral::CLI.run(["new", "demo"], cwd: dir, env: {}, out: out, err: err)).to eq(0), err.string
      expect(File.file?(File.join(root, "CMakeLists.txt"))).to be true
      expect(Feral::CLI.run(["test"], cwd: root, env: {}, out: out, err: err)).to eq(0), err.string
      expect(Feral::CLI.run(["run"], cwd: root, env: {}, out: out, err: err)).to eq(0), err.string
      binary = File.join(root, "build/desktop/debug/demo")
      stdout, status = Open3.capture2(binary)
      expect(status.success?).to be true
      expect(stdout).to eq("Hello from demo!\n")
    end
  end
end
