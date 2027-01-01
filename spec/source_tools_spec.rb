require "spec_helper"

RSpec.describe "C++ source capabilities" do
  it "installs independent native targets and instruments future first-party libraries" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      project = Feral::Project.new(File.join(root, "Feralfile"))
      editor = Feral::ProjectEditor.new(project)
      %w[coverage clang-format clang-tidy].each { |name| editor.use(name) }
      editor.library("simulation")
      path = File.join(root, "CMakeLists.txt")
      before = File.binread(path)
      %w[coverage clang-format clang-tidy].each { |name| editor.use(name) }
      expect(File.binread(path)).to eq(before)
      document = CMake::AST.parse(before)
      expect(document.commands(:feral_coverage).map { |c| c.arguments.first.raw }).to eq(%w[demo demo_smoke simulation])
      expect(File.file?(File.join(root, ".clang-format"))).to be true
      expect(File.file?(File.join(root, ".clang-tidy"))).to be true
      expect(File.exist?(File.join(root, "tools/feral_coverage.rb"))).to be false
      expect(File.exist?(File.join(root, "tools/feral_source_tool.rb"))).to be false
      %w[FeralCoverage FeralFormat FeralLint].each do |name|
        source = File.binread(File.join(root, "cmake/#{name}.cmake"))
        expect(source).not_to match(/feral_(coverage|source_tool)\.rb|find_program\([^)]*ruby/i)
      end
      invocation = Feral::Invocation.new(project: project, configuration: "desktop-coverage", command: "coverage")
      expect(invocation.configure_options).to include("-DFERAL_COVERAGE=ON")
    end
  end
end
