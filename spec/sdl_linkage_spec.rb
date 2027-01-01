require "spec_helper"
require "open3"

RSpec.describe "SDL linkage policy" do
  def document
    CMake::AST.parse("cmake_minimum_required(VERSION #{Feral::DependencyVersions::CMAKE_MINIMUM})\nproject(sample LANGUAGES CXX)\nadd_executable(sample main.cpp)\n")
  end

  def configured_document
    doc = document
    Feral::Recipes.fetch("sdl3").apply(doc)
    Feral::Recipes.fetch("sdl_ttf").apply(doc)
    doc
  end

  def package(root, name, version, target)
    dir = File.join(root, "prefix", "lib", "cmake", name)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "#{name}Config.cmake"), "add_library(#{target} INTERFACE IMPORTED)\n")
    File.write(File.join(dir, "#{name}ConfigVersion.cmake"), <<~CMAKE)
      set(PACKAGE_VERSION #{version})
      if(NOT PACKAGE_FIND_VERSION VERSION_GREATER PACKAGE_VERSION)
        set(PACKAGE_VERSION_COMPATIBLE TRUE)
      endif()
    CMAKE
    dir
  end

  def source_stub(root, name, target, extra: "")
    dir = File.join(root, name)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "CMakeLists.txt"), "cmake_minimum_required(VERSION #{Feral::DependencyVersions::CMAKE_MINIMUM})\nproject(#{name} LANGUAGES NONE)\nadd_library(#{name}_stub INTERFACE)\nadd_library(#{target} ALIAS #{name}_stub)\n#{extra}\n")
    dir
  end

  it "provides explicit system discovery and the current pinned fallback for both libraries" do
    doc = configured_document
    text = doc.to_source
    expect(text).to include('GIT_TAG "release-3.4.22"', 'GIT_TAG "release-3.2.2"',
      "find_package(SDL3 3.2.6 CONFIG QUIET)", "find_package(SDL3_ttf 3.2.2 CONFIG QUIET)",
      'FERAL_SDL3_PROVIDER STREQUAL "SYSTEM"', 'set(FERAL_SDL3_PROVIDER SYSTEM)', 'set(FERAL_SDL3_PROVIDER SOURCE)')
    expect(doc.nodes.grep(CMake::AST::Command).none? { |c| c.name.casecmp?("set") && c.arguments.first.raw == "BUILD_SHARED_LIBS" }).to be true
    %w[sdl3 sdl_ttf].each { |name| Feral::Recipes.fetch(name).apply(doc) }
    expect(doc.to_source).to eq(text)
  end

  it "migrates exact previous SDL recipes but refuses customized static policy" do
    doc = document
    old_sdl = Feral::Recipes.fetch("sdl3").instance_variable_get(:@legacy)
    old_ttf = Feral::Recipes.fetch("sdl_ttf").instance_variable_get(:@legacy)
    old_sdl.apply(doc)
    old_ttf.apply(doc)
    Feral::Recipes.fetch("sdl3").apply(doc)
    Feral::Recipes.fetch("sdl_ttf").apply(doc)
    expect(doc.to_source).to include("find_package(SDL3_ttf 3.2.2 CONFIG QUIET)")
    expect(doc.to_source).not_to include('GIT_TAG "release-3.4.0"')

    doc = document
    old_sdl.apply(doc)
    old_ttf.apply(doc)
    policy = doc.commands(:set).find { |command| command.arguments.first.raw == "BUILD_SHARED_LIBS" }
    doc.replace(policy, "set(BUILD_SHARED_LIBS ON)")
    expect { Feral::Recipes.fetch("sdl_ttf").apply(doc) }.to raise_error(Feral::Error, /conflicting/)
  end

  it "configures installed SDL and SDL_ttf without populating sources in AUTO and SYSTEM" do
    skip "requires CMake" unless system("cmake", "--version", out: File::NULL, err: File::NULL)
    Dir.mktmpdir do |root|
      File.write(File.join(root, "CMakeLists.txt"), configured_document.to_source)
      File.write(File.join(root, "main.cpp"), "int main() {}\n")
      sdl = package(root, "SDL3", "3.2.10", "SDL3::SDL3")
      ttf = package(root, "SDL3_ttf", "3.2.2", "SDL3_ttf::SDL3_ttf")
      %w[AUTO SYSTEM].each do |mode|
        build = File.join(root, mode)
        output, status = Open3.capture2e("cmake", "-S", root, "-B", build,
          "-DFERAL_DEPENDENCIES=#{mode}", "-DSDL3_DIR=#{sdl}", "-DSDL3_ttf_DIR=#{ttf}",
          "-DFETCHCONTENT_FULLY_DISCONNECTED=ON")
        expect(status.success?).to be true, output
        expect(output).to include("SDL3 SYSTEM", "SDL3_ttf SYSTEM")
        expect(Dir.glob(File.join(build, "_deps/feral_sdl*"))).to be_empty
      end
    end
  end

  it "uses the explicit source fallback without mixing installed SDL_ttf or downloading in the test" do
    skip "requires CMake" unless system("cmake", "--version", out: File::NULL, err: File::NULL)
    Dir.mktmpdir do |root|
      File.write(File.join(root, "CMakeLists.txt"), configured_document.to_source)
      File.write(File.join(root, "main.cpp"), "int main() {}\n")
      sdl = package(root, "SDL3", "3.2.10", "SDL3::SDL3")
      ttf = package(root, "SDL3_ttf", "3.2.2", "SDL3_ttf::SDL3_ttf")
      sdl_src = source_stub(root, "sdl_source", "SDL3::SDL3")
      ttf_src = source_stub(root, "ttf_source", "SDL3_ttf::SDL3_ttf", extra: <<~CMAKE)
        if(BUILD_SHARED_LIBS)
          message(FATAL_ERROR "Expected static SDL_ttf source policy")
        endif()
      CMAKE
      output, status = Open3.capture2e("cmake", "-S", root, "-B", File.join(root, "source-build"),
        "-DFERAL_DEPENDENCIES=SOURCE", "-DSDL3_DIR=#{sdl}", "-DSDL3_ttf_DIR=#{ttf}",
        "-DFETCHCONTENT_SOURCE_DIR_FERAL_SDL3=#{sdl_src}", "-DFETCHCONTENT_SOURCE_DIR_FERAL_SDL_TTF=#{ttf_src}")
      expect(status.success?).to be true, output
      expect(output).to include("SDL3 SOURCE", "SDL3_ttf SOURCE")
      expect(output).not_to include("SDL3 SYSTEM", "SDL3_ttf SYSTEM")
    end
  end
end
