require "spec_helper"

RSpec.describe Feral::ProjectEditor do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      @editor = described_class.new(Feral::Project.new(File.join(@root, "Feralfile")))
      example.run
    end
  end

  def document
    CMake::AST.parse_file(File.join(@root, "CMakeLists.txt"))
  end

  it "creates a library and links it without duplicate commands" do
    2.times { @editor.library("simulation"); @editor.link("demo", "simulation") }
    expect(File.file?(File.join(@root, "src/simulation/simulation.cpp"))).to be true
    expect(document.commands(:add_library).length).to eq(1)
    expect(document.commands(:target_link_libraries).first.arguments.map(&:raw)).to eq(%w[demo PRIVATE simulation])
  end

  it "adds pinned dependency declarations before targets and rejects conflicts" do
    2.times { @editor.dependency("skypjack/entt@v3.15.0") }
    expect(document.commands(:FetchContent_Declare).length).to eq(1)
    expect(document.commands.map { |c| c.name.downcase }.index("fetchcontent_makeavailable")).to be < document.commands.map { |c| c.name.downcase }.index("add_executable")
    expect { @editor.dependency("skypjack/entt@v3.14.0") }.to raise_error(Feral::Error)
  end

  it "converts the untouched smoke test to Catch2" do
    2.times { @editor.catch2 }
    expect(File.read(File.join(@root, "tests/smoke.cpp"))).to include("TEST_CASE")
    expect(document.commands(:FetchContent_Declare).length).to eq(1)
  end
end
