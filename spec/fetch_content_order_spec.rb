require "feral"

RSpec.describe Feral::ProjectEditor do
  let(:editor) { described_class.allocate }

  def install(document, name = "catch2")
    editor.send(:add_dependency, document, name, "catchorg", "Catch2", "v3.5.2")
  end

  def commands(document)
    document.commands.map { |command| command.name.downcase }
  end

  it "inserts include, declaration and population in execution order" do
    document = CMake::AST.parse("project(sample)\nadd_executable(sample main.cpp)\n")
    install(document)
    expect(commands(document)).to eq(%w[project include fetchcontent_declare fetchcontent_makeavailable add_executable])
    before = document.to_source
    install(document)
    expect(document.to_source).to eq(before)
  end

  it "repairs an existing reversed population without duplicating declarations" do
    document = CMake::AST.parse(<<~CMAKE)
      project(sample)
      include(FetchContent)
      FetchContent_MakeAvailable(catch2)
      FetchContent_Declare(catch2 GIT_REPOSITORY "https://github.com/catchorg/Catch2.git" GIT_TAG "v3.5.2")
      add_executable(sample main.cpp)
    CMAKE
    install(document)
    expect(commands(document)).to eq(%w[project include fetchcontent_declare fetchcontent_makeavailable add_executable])
    before = document.to_source
    install(document)
    expect(document.to_source).to eq(before)
  end
end
