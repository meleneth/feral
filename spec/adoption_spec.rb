require "feral"
require "tmpdir"
require "stringio"

RSpec.describe "Existing project adoption" do
  it "discovers a native executable without configuring or rewriting CMake" do
    Dir.mktmpdir do |root|
      native = "project(legacy LANGUAGES CXX)\nadd_executable(game engine.cpp)\n"
      File.write(File.join(root, "CMakeLists.txt"), native)
      out = StringIO.new
      expect(Feral::CLI.run(%w[init --dry-run], cwd: root, out: out)).to eq(0)
      data = JSON.parse(out.string)
      expect(data["runtime"]["default_target"]).to eq("game")
      expect(File.exist?(File.join(root, "Feralfile"))).to be(false)
      File.write(File.join(root, "Feralfile"), out.string)
      project = Feral::Project.new(File.join(root, "Feralfile"))
      expect(project.primary_target).to eq("game")
      expect(File.read(File.join(root, "CMakeLists.txt"))).to eq(native)
    end
  end

  it "leaves ambiguous executable choice unresolved and accepts an override" do
    Dir.mktmpdir do |root|
      File.write(File.join(root, "CMakeLists.txt"), "project(legacy)\nadd_executable(one one.cpp)\nadd_executable(two two.cpp)\n")
      out = StringIO.new
      expect(Feral::CLI.run(%w[init --dry-run --target two], cwd: root, out: out)).to eq(0)
      expect(JSON.parse(out.string).dig("runtime", "default_target")).to eq("two")
      out = StringIO.new
      expect(Feral::CLI.run(%w[init --dry-run], cwd: root, out: out)).to eq(0)
      expect(JSON.parse(out.string)["runtime"]).to eq({})
    end
  end
  it "permits an artifact-relative runtime working directory" do
    require "feral/adoption"
    Dir.mktmpdir do |root|
      File.write(File.join(root, "CMakeLists.txt"), "project(legacy)\nadd_executable(legacy main.cpp)\n")
      data = JSON.parse(Feral::Adoption.new(root).run(dry_run: true))
      data.fetch("runtime")["working_directory"] = "@artifact"
      File.write(File.join(root, "Feralfile"), JSON.pretty_generate(data))
      expect(Feral::Project.new(File.join(root, "Feralfile")).runtime["working_directory"]).to eq("@artifact")
    end
  end

end
