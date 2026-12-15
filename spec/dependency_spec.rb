require "spec_helper"
require "open3"

RSpec.describe Feral::Dependency do
  it "builds generated consumers in all modes and falls back on incompatible versions" do
    files = Feral::CppProject.build("probe") do
      dependency :sml
      dependency :catch2
      docker install: [:catch2]
      source "test.cpp", "#include <boost/sml.hpp>\nint probe(){return VALUE;}\n"
      executable :tests, sources: ["test.cpp"], links: ["sml::sml", "Catch2::Catch2WithMain"]
      test :unit, target: :tests
    end
    expect(files["Dockerfile"].index("libcatch2-dev")).to be < files["Dockerfile"].index("COPY")
    Dir.mktmpdir do |dir|
      files.each { |path, text| File.write("#{dir}/#{path}", text) }
      FileUtils.mkdir_p("#{dir}/sml/include/boost")
      File.write("#{dir}/sml/include/boost/sml.hpp", "#define VALUE 0\n")
      FileUtils.mkdir_p("#{dir}/catch")
      File.write("#{dir}/catch/main.cpp", "int probe(); int main(){return probe();}\n")
      File.write("#{dir}/catch/CMakeLists.txt", "add_library(unit STATIC main.cpp)\nadd_library(Catch2::Catch2WithMain ALIAS unit)\n")
      File.write("#{dir}/smlConfig.cmake", "add_library(sml::sml INTERFACE IMPORTED)\nset_property(TARGET sml::sml PROPERTY INTERFACE_INCLUDE_DIRECTORIES \"#{dir}/sml/include\")\n")
      File.write("#{dir}/Catch2Config.cmake", "add_library(Catch2::Catch2WithMain INTERFACE IMPORTED)\nset_property(TARGET Catch2::Catch2WithMain PROPERTY INTERFACE_SOURCES \"#{dir}/catch/main.cpp\")\n")
      %w[sml Catch2].each do |pkg|
        File.write("#{dir}/#{pkg}ConfigVersion.cmake", "set(PACKAGE_VERSION_COMPATIBLE TRUE)\n")
      end
      %w[SYSTEM SOURCE AUTO bad].each do |mode|
        File.write("#{dir}/smlConfigVersion.cmake", "set(PACKAGE_VERSION_UNSUITABLE TRUE)\n") if mode == "AUTO"
        output, status = Open3.capture2e("cmake", "-S", dir, "-B", "#{dir}/#{mode}",
          "-DFERAL_DEPENDENCIES=#{mode == 'bad' ? 'SYSTEM' : mode}", "-Dsml_DIR=#{dir}", "-DCatch2_DIR=#{dir}",
          "-DFETCHCONTENT_SOURCE_DIR_SML=#{dir}/sml", "-DFETCHCONTENT_SOURCE_DIR_CATCH2=#{dir}/catch",
          "-DCMAKE_FIND_USE_PACKAGE_REGISTRY=OFF", "-DCMAKE_FIND_USE_CMAKE_SYSTEM_PATH=OFF",
          "-DCMAKE_MAKE_PROGRAM=/usr/bin/make", "-DCMAKE_CXX_COMPILER=/usr/bin/c++")
        if mode == "bad"
          expect(status).not_to be_success
          expect(output).to include("Missing or incompatible sml")
          next
        end
        expect(status).to be_success, output
        expect(output).to include("sml #{mode == 'SYSTEM' ? 'SYSTEM' : 'SOURCE'}", "Catch2 #{mode == 'SOURCE' ? 'SOURCE' : 'SYSTEM'}")
        expect(system("cmake", "--build", "#{dir}/#{mode}")).to be(true)
        expect(system("ctest", "--test-dir", "#{dir}/#{mode}", "--no-tests=error")).to be(true)
      end
    end
  end
end
