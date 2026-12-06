require "spec_helper"

RSpec.describe "Graphics and target-scoped recipes" do
  it "installs SDL before TTF and attaches only to the requested target" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile")))
      editor.library("presentation")
      editor.use("sdl_ttf", target: "presentation")
      path = File.join(root, "CMakeLists.txt")
      before = File.binread(path)
      editor.use("sdl_ttf", target: "presentation")
      expect(File.binread(path)).to eq(before)
      doc = CMake::AST.parse(before)
      expect(doc.commands(:FetchContent_Declare).map { |x| x.arguments.first.raw }).to eq(%w[feral_sdl3 feral_sdl_ttf])
      expect(doc.commands(:target_link_libraries).map { |x| x.arguments.map(&:raw) }).to eq([%w[presentation PRIVATE SDL3_ttf::SDL3_ttf]])
    end
  end

  it "loads Manyfold as build tooling without inventing a link target" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile")))
      editor.use("manyfold")
      doc = CMake::AST.parse_file(File.join(root, "CMakeLists.txt"))
      expect(doc.commands(:FetchContent_Declare).first.arguments.first.raw).to eq("feral_manyfold")
      expect(doc.commands(:target_link_libraries)).to be_empty
      expect { editor.use("manyfold", target: "demo") }.to raise_error(Feral::Error)
    end
  end
end
