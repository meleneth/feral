require "spec_helper"

RSpec.describe Feral::CppProject do
  it "generates multiple executables sharing a library without writing files" do
    files = described_class.build("coelacanth") do
      source "src/shared.cpp", "int shared() { return 1; }\n"
      source "src/client.cpp", "int main() { return 0; }\n"
      source "src/server.cpp", "int main() { return 0; }\n"
      library :protocol, sources: ["src/shared.cpp"]
      executable :client, sources: ["src/client.cpp"], links: [:protocol]
      executable :server, sources: ["src/server.cpp"], links: [:protocol]
      test :smoke, target: :client
    end
    doc = CMake::AST.parse(files.fetch("CMakeLists.txt"))
    expect(doc.commands("add_executable").size).to eq(2)
    expect(doc.commands("add_library").size).to eq(1)
    expect(doc.commands("target_link_libraries").size).to eq(2)
    expect(doc.commands("add_test").size).to eq(1)
    expect(files.fetch("src/shared.cpp")).to eq("int shared() { return 1; }\n")
  end

  it "rejects missing source declarations" do
    expect { described_class.build("demo") { executable :app, sources: ["missing.cpp"] } }.to raise_error(ArgumentError, /missing source/)
  end

  it "rejects target cycles" do
    expect do
      described_class.build("demo") do
        source "a.cpp", ""
        library :a, sources: ["a.cpp"], links: [:b]
        library :b, sources: ["a.cpp"], links: [:a]
      end
    end.to raise_error(ArgumentError, /cyclic/)
  end

  it "rejects duplicate targets and paths escaping the project" do
    expect { described_class.build("demo") { source "../outside.cpp", "" } }.to raise_error(ArgumentError)
    expect do
      described_class.build("demo") do
        executable :app, sources: ["a.cpp"]
        executable :app, sources: ["b.cpp"]
      end
    end.to raise_error(ArgumentError, /duplicate target/)
  end
  it "declares pinned external dependencies before linking their targets" do
    files = described_class.build("demo") do
      dependency :sml
      dependency :catch2
      source "src/main.cpp", "int main() { return 0; }\n"
      executable :app, sources: ["src/main.cpp"], links: ["sml::sml"]
    end
    cmake = files.fetch("CMakeLists.txt")
    expect(cmake).to include("v1.1.11", "v3.8.1", "sml::sml")
    expect(cmake.index("FetchContent_MakeAvailable")).to be < cmake.index("add_executable")
  end

  it "rejects undeclared external targets" do
    expect do
      described_class.build("demo") do
        source "src/main.cpp", ""
        executable :app, sources: ["src/main.cpp"], links: ["sml::sml"]
      end
    end.to raise_error(ArgumentError, /expected library/)
  end
end
