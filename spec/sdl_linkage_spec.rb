require "feral"

RSpec.describe "SDL linkage policy" do
  def document
    CMake::AST.parse("project(sample)\nadd_executable(sample main.cpp)\n")
  end

  it "sets SDL_ttf static policy before population" do
    doc = document
    Feral::Recipes.fetch("sdl3").apply(doc)
    Feral::Recipes.fetch("sdl_ttf").apply(doc)
    commands = doc.commands
    policy = commands.find { |c| c.name.casecmp?("set") && c.arguments.first.raw == "BUILD_SHARED_LIBS" }
    population = commands.find { |c| c.name.casecmp?("FetchContent_MakeAvailable") && c.arguments.first.raw == "feral_sdl_ttf" }
    expect(policy.arguments[1].raw).to eq("OFF")
    expect(commands.index(policy)).to be < commands.index(population)
    before = doc.to_source
    Feral::Recipes.fetch("sdl_ttf").apply(doc)
    expect(doc.to_source).to eq(before)
  end

  it "upgrades the exact legacy recipe idempotently" do
    doc = document
    recipe = Feral::Recipes.fetch("sdl_ttf")
    recipe.apply(doc)
    policy = doc.commands(:set).find { |c| c.arguments.first.raw == "BUILD_SHARED_LIBS" }
    doc.remove(policy)
    recipe.apply(doc)
    expect(doc.commands(:set).count { |c| c.arguments.first.raw == "BUILD_SHARED_LIBS" }).to eq(1)
    before = doc.to_source
    recipe.apply(doc)
    expect(doc.to_source).to eq(before)
  end
end
