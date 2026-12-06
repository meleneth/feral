require "spec_helper"
require "open3"

RSpec.describe "Prerequisite history" do
  def history(root)
    output, status = Open3.capture2e("git", "-C", root, "log", "--format=%s")
    raise output unless status.success?
    output.lines.map(&:strip)
  end

  it "commits SDL separately from SDL_ttf and does not link the prerequisite implicitly" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile")))
      editor.use("sdl_ttf")
      before = history(root)
      expect(before.take(2)).to eq(["Install sdl_ttf recipe", "Install sdl3 prerequisite"])
      editor.use("sdl_ttf")
      expect(history(root)).to eq(before)
      doc = CMake::AST.parse_file(File.join(root, "CMakeLists.txt"))
      expect(doc.commands(:target_link_libraries).first.arguments.map(&:raw)).to eq(%w[demo PRIVATE SDL3_ttf::SDL3_ttf])
    end
  end

  it "commits Manyfold installation separately from a named asset pipeline" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile")))
      editor.assets("models")
      before = history(root)
      expect(before.take(2)).to eq(["Add models asset pipeline", "Install manyfold prerequisite"])
      editor.assets("models")
      editor.use("manyfold")
      expect(history(root)).to eq(before)
    end
  end
end
