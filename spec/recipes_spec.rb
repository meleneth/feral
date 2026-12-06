require "spec_helper"

RSpec.describe Feral::Recipes do
  it "installs the Fairlanes core dependency recipes in order and idempotently" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile")))
      %w[entt sml eventpp json fmt].each { |name| editor.use(name) }
      path = File.join(root, "CMakeLists.txt")
      before = File.binread(path)
      %w[entt sml eventpp json fmt].each { |name| editor.use(name) }
      expect(File.binread(path)).to eq(before)
      doc = CMake::AST.parse(before)
      expect(doc.commands(:FetchContent_Declare).length).to eq(5)
      expect(doc.commands(:target_link_libraries).first.arguments.map(&:raw)).to eq(
        %w[demo PRIVATE EnTT::EnTT Boost::sml eventpp::eventpp nlohmann_json::nlohmann_json fmt::fmt])
      expect(doc.commands(:target_include_directories).length).to eq(3)
      expect { editor.use("unknown") }.to raise_error(Feral::Error)
      expect(File.binread(path)).to eq(before)
    end
  end
end
