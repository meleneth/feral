require "feral"
require "feral/cmake_interrogation"
require "tmpdir"

RSpec.describe Feral::CMakeInterrogation do
  around do |example|
    Dir.mktmpdir do |root|
      path = File.join(root, "Feralfile")
      File.write(path, JSON.generate(schema: 1, name: "sample", language: "cpp"))
      @context = Feral::Invocation.new(project: Feral::Project.new(path), configuration: "desktop-asan", command: "status")
      example.run
    end
  end

  it "requests the codemodel before configuring with active profile options" do
    configuration = double("configuration")
    graph = double("graph", source_dir: @context.project.root, build_dir: @context.build_dir)
    expect(graph).to receive(:configuration).with("Debug").and_return(configuration)
    expect(CMake::AST::FileAPI).to receive(:read).with(@context.build_dir).and_return(graph)
    runner = lambda do |*args|
      expect(File.file?(File.join(@context.build_dir, ".cmake/api/v1/query/codemodel-v2"))).to be true
      expect(args).to eq(["cmake", "-S", @context.project.root, "-B", @context.build_dir,
                          "-DCMAKE_BUILD_TYPE=Debug", "-DFERAL_SANITIZER=address", "-DFERAL_CLANG_TIDY=OFF"])
      true
    end
    expect(described_class.new(@context, runner: runner).run).to equal(configuration)
  end

  it "never reads old replies when configure fails" do
    expect(CMake::AST::FileAPI).not_to receive(:read)
    expect { described_class.new(@context, runner: ->(*) { false }).run }.to raise_error(Feral::Error, /interrogation failed/)
  end
end
