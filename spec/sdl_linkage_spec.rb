require "feral"

RSpec.describe "SDL linkage policy" do
  def document
    CMake::AST.parse("project(sample)\nadd_executable(sample main.cpp)\n")
  end

  it "prefers installed SDL3 and preserves the pinned static fallback" do
    doc = document
    recipe = Feral::Recipes.fetch("sdl3")
    recipe.apply(doc)
    declaration = doc.commands(:FetchContent_Declare).fetch(0)
    expect(declaration.arguments.map(&:raw).last(7)).to eq(
      %w[GIT_TAG "release-3.4.0" FIND_PACKAGE_ARGS 3.2.6 CONFIG NAMES SDL3]
    )
    expect(doc.commands(:set).find { |command| command.arguments.first.raw == "SDL_STATIC" }.arguments[1].raw).to eq("ON")
    before = doc.to_source
    recipe.apply(doc)
    expect(doc.to_source).to eq(before)

    doc.replace(declaration, declaration.to_source.delete_suffix(" FIND_PACKAGE_ARGS 3.2.6 CONFIG NAMES SDL3)") + ")")
    before = doc.to_source
    recipe.apply(doc)
    expect(doc.to_source).to eq(before)
  end

  it "sets SDL_ttf static policy before population" do
    doc = document
    Feral::Recipes.fetch("sdl3").apply(doc)
    Feral::Recipes.fetch("sdl_ttf").apply(doc)
    commands = doc.commands
    policy = commands.find { |c| c.name.casecmp?("set") && c.arguments.first.raw == "BUILD_SHARED_LIBS" }
    population = commands.find { |c| c.name.casecmp?("FetchContent_MakeAvailable") && c.arguments.first.raw == "feral_sdl_ttf" }
    expect(policy.arguments.map(&:raw)).to eq(%w[BUILD_SHARED_LIBS OFF])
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

  it "upgrades the cache default without changing authored policies" do
    doc = document
    recipe = Feral::Recipes.fetch("sdl_ttf")
    recipe.apply(doc)
    expected = doc.to_source
    policy = doc.commands(:set).first
    doc.replace(policy, 'set(BUILD_SHARED_LIBS OFF CACHE BOOL "Feral dependency policy")')
    recipe.apply(doc)
    expect(doc.to_source).to eq(expected)

    doc.replace(doc.commands(:set).first, "set(BUILD_SHARED_LIBS ON)")
    expect { recipe.apply(doc) }.to raise_error(Feral::Error, /conflicting/)
  end
end
