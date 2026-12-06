require "feral"
require "feral/cmake_inventory"
require "tmpdir"

RSpec.describe Feral::CMakeInventory do
  it "extracts dependencies and target links without evaluating CMake" do
    Dir.mktmpdir do |root|
      File.write(File.join(root, "CMakeLists.txt"), <<~CMAKE)
        project(example)
        FetchContent_Declare(foo GIT_REPOSITORY "https://example.com/foo.git" GIT_TAG v1)
        FetchContent_MakeAvailable(foo)
        find_package(Threads REQUIRED)
        add_executable(example main.cpp)
        target_link_libraries(example PRIVATE foo Threads::Threads)
        include(cmake/deps.cmake)
        add_subdirectory(src)
        if(UNDEFINED_OPTION)
          find_package(Optional)
        endif()
        message(FATAL_ERROR "must not execute")
      CMAKE
      FileUtils.mkdir_p(File.join(root, "cmake"))
      FileUtils.mkdir_p(File.join(root, "src"))
      File.write(File.join(root, "cmake/deps.cmake"), "find_package(ZLIB REQUIRED)\ninclude(cmake/deps.cmake)\n")
      File.write(File.join(root, "src/CMakeLists.txt"), "add_library(core STATIC core.cpp)\n")
      inventory = described_class.new(root)
      expect(inventory.errors).to be_empty
      expect(inventory.files).to contain_exactly("CMakeLists.txt", "cmake/deps.cmake", "src/CMakeLists.txt")
      expect(inventory.dependencies.map(&:name)).to include("foo", "Threads", "ZLIB", "Optional")
      expect(inventory.dependencies.find { |entry| entry.name == "Optional" }.nested).to be true
      expect(inventory.targets.map(&:name)).to contain_exactly("example", "core")
      expect(inventory.links.first.arguments).to eq(%w[PRIVATE foo Threads::Threads])
    end
  end

  it "does not follow includes outside the project root" do
    Dir.mktmpdir do |parent|
      root = File.join(parent, "project")
      Dir.mkdir(root)
      File.write(File.join(parent, "outside.cmake"), "find_package(Outside)\n")
      File.write(File.join(root, "CMakeLists.txt"), "include(../outside.cmake)\n")
      expect(described_class.new(root).dependencies).to be_empty
    end
  end
end
