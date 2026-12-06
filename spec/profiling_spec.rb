require "spec_helper"
require "open3"

RSpec.describe "Tracy profiling" do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      @project = Feral::Project.new(File.join(@root, "Feralfile"))
      @editor = Feral::ProjectEditor.new(@project)
      example.run
    end
  end

  it "installs one module and instruments selected targets idempotently" do
    @editor.library("simulation")
    @editor.use("tracy", target: "simulation")
    @editor.use("tracy")
    path = File.join(@root, "CMakeLists.txt")
    before = File.binread(path)
    @editor.use("tracy", target: "simulation")
    expect(File.binread(path)).to eq(before)
    doc = CMake::AST.parse(before)
    expect(doc.commands(:feral_tracy).map { |c| c.arguments.first.raw }).to eq(%w[simulation demo])
    module_doc = CMake::AST.parse_file(File.join(@root, "cmake/FeralTracy.cmake"))
    expect(module_doc.commands(:FetchContent_Declare).length).to eq(1)
  end

  it "selects an isolated optimized profiling build and requires the module" do
    invocation = Feral::Invocation.new(project: @project, configuration: "desktop-tracy", command: "build")
    expect(invocation.cmake_config).to eq("RelWithDebInfo")
    expect(invocation.configure_options).to include("-DFERAL_TRACY=ON")
    expect { Feral::Lifecycle.new(invocation).configure }.to raise_error(Feral::Error, /use tracy/)
  end

  it "builds the disabled path without downloading Tracy or evaluating plot arguments" do
    @editor.use("tracy")
    File.write(File.join(@root, "src/main.cpp"), <<~CPP)
      #include <feral/profile.hpp>
      int main() {
        int counter = 0;
        FERAL_ZONE();
        FERAL_FRAME();
        FERAL_PLOT("counter", ++counter);
        return counter;
      }
    CPP
    invocation = Feral::Invocation.new(project: @project, configuration: "desktop", command: "run")
    Feral::Lifecycle.new(invocation).run
    expect(Dir.glob(File.join(invocation.build_dir, "_deps/feral_tracy_src*"))).to be_empty
  end
end
