require "spec_helper"
require "open3"

RSpec.describe "Generated content" do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      @editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(@root, "Feralfile")))
      example.run
    end
  end

  it "creates explicit Ruby build edges and preserves authored DSL on repeated setup" do
    @editor.codegen("skills")
    path = File.join(@root, "CMakeLists.txt")
    before = File.binread(path)
    File.write(File.join(@root, "content/skills.rb"), "entry :fire, 42\n")
    Feral::GitRepository.new(@root).commit("Author skills catalog", paths: ["content/skills.rb"])
    @editor.codegen("skills")
    expect(File.binread(path)).to eq(before)
    expect(File.read(File.join(@root, "content/skills.rb"))).to eq("entry :fire, 42\n")
    doc = CMake::AST.parse(before)
    expect(doc.commands(:add_custom_command).length).to eq(1)
    expect(doc.commands(:add_dependencies).first.arguments.map(&:raw)).to eq(%w[demo skills_generate])
    output = File.join(@root, "generated/skills.hpp")
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, File.join(@root, "tools/generate_skills.rb"),
      "--input", File.join(@root, "content/skills.rb"), "--output", output)
    expect(status.success?).to be(true), stdout + stderr
    expect(File.read(output)).to include("inline constexpr int fire = 42;")
    expect(doc.commands(:add_custom_command).first.arguments.map(&:raw)).to include("--input", "--output")
    help, status = Open3.capture2e(RbConfig.ruby, File.join(@root, "tools/generate_skills.rb"), "--help")
    expect(status.success?).to be true
    expect(help).to include("--input PATH", "--output PATH")
    _, status = Open3.capture2e(RbConfig.ruby, File.join(@root, "tools/generate_skills.rb"), "--input", File.join(@root, "content/skills.rb"))
    expect(status.success?).to be false
  end

  it "preserves the existing calling convention of authored legacy compilers" do
    @editor.codegen("skills")
    cmake = File.join(@root, "CMakeLists.txt")
    script = File.join(@root, "tools/generate_skills.rb")
    File.binwrite(cmake, File.binread(cmake).sub(" --input ", " ").sub(" --output ", " "))
    source = "# Authored legacy compiler\n"
    File.binwrite(script, source)
    Feral::GitRepository.new(@root).commit("Legacy authoring contract", paths: ["CMakeLists.txt", "tools/generate_skills.rb"])
    before = File.binread(cmake)
    @editor.codegen("skills")
    expect(File.binread(cmake)).to eq(before)
    expect(File.binread(script)).to eq(source)
  end

  it "generates a Manyfold asset library and explicit embed producer idempotently" do
    @editor.assets("models")
    path = File.join(@root, "CMakeLists.txt")
    before = File.binread(path)
    @editor.assets("models")
    expect(File.binread(path)).to eq(before)
    doc = CMake::AST.parse(before)
    expect(doc.commands(:manyfold_add_library).first.arguments.map(&:raw)).to eq(%w[TARGET models_assets SOURCE_DIR assets/models])
    expect(doc.commands(:manyfold_embed).first.arguments.last.raw).to eq("models_assets_cook")
    expect(File.read(File.join(@root, "assets/models/triangle/asset.rb"))).to include("asset :mesh")
  end
end
