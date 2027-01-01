require "spec_helper"

RSpec.describe Feral::ModuleInspection do
  it "distinguishes absent, installed and damaged modules without writing files" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      project = Feral::Project.new(File.join(root, "Feralfile"))
      entry = Feral::Modules.fetch("coverage")
      expect(described_class.new(project).inspect(entry).state).to eq("available")
      Feral::ProjectEditor.new(project).use("coverage")
      expect(described_class.new(project).inspect(entry).state).to eq("installed")
      File.delete(File.join(root, "cmake/FeralCoverage.cmake"))
      out = StringIO.new
      expect(Feral::CLI.run(%w[module doctor coverage], cwd: root, env: {}, out: out)).to eq(1)
      expect(out.string).to include("incomplete", "cmake/FeralCoverage.cmake")
      expect(File.exist?(File.join(root, "cmake/FeralCoverage.cmake"))).to be false
    end
  end

  it "checks actual recipe revision and target bindings" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      project = Feral::Project.new(File.join(root, "Feralfile"))
      editor = Feral::ProjectEditor.new(project)
      editor.library("simulation")
      editor.use("entt", target: "simulation")
      entry = Feral::Modules.fetch("entt")
      expect(described_class.new(project).inspect(entry, target: "simulation").state).to eq("installed")
      expect(described_class.new(project).inspect(entry).state).to eq("prerequisite")
      path = File.join(root, "CMakeLists.txt")
      File.write(path, File.read(path).sub("v3.15.0", "v3.14.0"))
      expect(described_class.new(project).inspect(entry, target: "simulation").state).to eq("outdated")
    end
  end
end
