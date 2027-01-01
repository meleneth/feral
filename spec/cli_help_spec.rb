require "spec_helper"

RSpec.describe "Feral command help" do
  it "documents every command and named option without resolving a project" do
    Dir.mktmpdir do |cwd|
      [%w[--help], %w[help], %w[-h]].each do |args|
        out = StringIO.new
        err = StringIO.new
        expect(Feral::CLI.run(args, program: "feral", cwd: cwd, env: {}, out: out, err: err)).to eq(0)
        expect(out.string).to include("Usage: feral", "--configuration", "--project", "--destination", "coverage", "codegen")
        expect(err.string).to eq("")
      end
      Feral::CLI::USAGE.each_key do |name|
        [%W[#{name} --help], %W[help #{name}]].each do |args|
          out = StringIO.new
          expect(Feral::CLI.run(args, program: "feral_bare", cwd: cwd, env: {}, out: out)).to eq(0)
          expect(out.string).to include("Usage: feral_bare #{name}")
        end
      end
    end
  end
end
