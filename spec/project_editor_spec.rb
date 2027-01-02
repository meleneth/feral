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
    expect(document.commands(:target_include_directories).map { |c| c.arguments.map(&:raw) }).to eq(
      [["simulation", "PUBLIC", %q{"${CMAKE_CURRENT_SOURCE_DIR}/include"}]]
    )
    expect(document.commands(:target_link_libraries).first.arguments.map(&:raw)).to eq(%w[demo PRIVATE simulation])
  end

  it "repairs a legacy library without changing its authored source or duplicating its public include edge" do
    @editor.library("simulation")
    cmake = File.join(@root, "CMakeLists.txt")
    source = File.join(@root, "src/simulation/simulation.cpp")
    File.write(cmake, File.readlines(cmake).reject { |line| line.start_with?("target_include_directories(simulation ") }.join)
    authored = "namespace simulation { int answer() { return 42; } }\n"
    File.write(source, authored)
    Feral::GitRepository.new(@root).commit("Simulate legacy scaffold", paths: %w[CMakeLists.txt src/simulation/simulation.cpp])

    2.times { @editor.library("simulation") }
    expect(File.read(source)).to eq(authored)
    expect(document.commands(:target_include_directories).map { |c| c.arguments.map(&:raw) }).to eq(
      [["simulation", "PUBLIC", %q{"${CMAKE_CURRENT_SOURCE_DIR}/include"}]]
    )
    Feral::GitRepository.new(@root).assert_clean!
  end

  it "preserves an existing equivalent public include declaration and authored private paths" do
    @editor.library("simulation")
    cmake = File.join(@root, "CMakeLists.txt")
    modified = File.readlines(cmake).reject { |line| line.start_with?("target_include_directories(simulation ") }.join
    modified += "target_include_directories(simulation PRIVATE internal PUBLIC include)\n"
    File.write(cmake, modified)
    Feral::GitRepository.new(@root).commit("Author custom include paths", paths: ["CMakeLists.txt"])
    @editor.library("simulation")
    expect(File.read(cmake)).to eq(modified)
    Feral::GitRepository.new(@root).assert_clean!
  end

  it "adds public headers even when codegen already provided a private include directory" do
    @editor.library("simulation")
    cmake = File.join(@root, "CMakeLists.txt")
    modified = File.readlines(cmake).reject { |line| line.start_with?("target_include_directories(simulation ") }.join
    modified += "target_include_directories(simulation PRIVATE generated)\n"
    File.write(cmake, modified)
    Feral::GitRepository.new(@root).commit("Simulate legacy codegen includes", paths: ["CMakeLists.txt"])
    @editor.library("simulation")
    expect(document.commands(:target_include_directories).map { |c| c.arguments.map(&:raw) }).to eq(
      [
        %w[simulation PRIVATE generated],
        ["simulation", "PUBLIC", %q{"${CMAKE_CURRENT_SOURCE_DIR}/include"}]
      ]
    )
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
