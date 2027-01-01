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
      pins = doc.commands(:FetchContent_Declare).to_h do |command|
        args = command.arguments.map(&:raw)
        [args.first, args[args.index("GIT_TAG") + 1]]
      end
      expect(pins).to eq(
        "feral_entt" => '"v4.0.0"', "feral_sml" => '"v1.2.0"',
        "feral_eventpp" => '"v0.1.3"', "feral_json" => '"v3.12.0"', "feral_fmt" => '"12.2.1"'
      )
      expect(before).to include("find_package(EnTT 4.0.0", "find_package(sml 1.2.0", "find_package(fmt 12.2.1")
      expect(doc.commands(:target_link_libraries).first.arguments.map(&:raw)).to eq(
        %w[demo PRIVATE EnTT::EnTT Boost::sml eventpp::eventpp nlohmann_json::nlohmann_json fmt::fmt])
      expect(doc.commands(:target_include_directories).length).to eq(3)
      expect { editor.use("unknown") }.to raise_error(Feral::Error)
      expect(File.binread(path)).to eq(before)
    end
  end

  it "upgrades recognized installed recipes and the old baseline without adding bindings" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile")))
      editor.use("entt")
      editor.use("sml")
      path = File.join(root, "CMakeLists.txt")
      readme_path = File.join(root, "README.md")
      current = File.binread(path)
      readme = File.binread(readme_path)
      previous = current.sub(Feral::DependencyVersions::CMAKE_MINIMUM, "3.24")
      old_readme = readme.sub(Feral::DependencyVersions::CMAKE_MINIMUM, "3.24")
      %w[entt sml].each do |name|
        entry = Feral::DependencyVersions.fetch(name)
        previous = previous.gsub(entry.tag, entry.previous_tag).gsub("find_package(#{name == "entt" ? "EnTT" : "sml"} #{entry.minimum}", "find_package(#{name == "entt" ? "EnTT" : "sml"} #{entry.previous_minimum}")
        old_readme = old_readme.gsub(entry.tag, entry.previous_tag)
      end
      File.write(path, previous)
      File.write(readme_path, old_readme)
      Feral::GitRepository.new(root).commit("Legacy fixture", paths: %w[CMakeLists.txt README.md])
      expect(editor.upgrade_dependencies).to include("cmake: 3.31.6", "entt: v4.0.0", "sml: v1.2.0")
      actual = File.binread(path)
      expect(actual).to include("cmake_minimum_required(VERSION 3.31.6)", "v4.0.0", "v1.2.0")
      expect(actual).not_to include("v3.15.0", "v1.1.8")
      expect(CMake::AST.parse(actual).commands(:target_link_libraries).map(&:to_source)).to eq(CMake::AST.parse(current).commands(:target_link_libraries).map(&:to_source))
      expect(File.binread(readme_path)).to include("v4.0.0", "v1.2.0")
      editor.upgrade_dependencies
      expect(File.binread(path)).to eq(actual)
      Feral::GitRepository.new(root).assert_clean!
    end
  end
end
