require "spec_helper"
require "open3"

RSpec.describe "Generated desktop project" do
  it "creates, configures, builds, tests and runs a project" do
    Dir.mktmpdir do |dir|
      root = File.join(dir, "demo")
      out, err = StringIO.new, StringIO.new
      expect(Feral::CLI.run(["new", "demo"], cwd: dir, env: {}, out: out, err: err)).to eq(0), err.string
      expect(File.file?(File.join(root, "CMakeLists.txt"))).to be true
      expect(Feral::CLI.run(["test"], cwd: root, env: {}, out: out, err: err)).to eq(0), err.string
      expect(Feral::CLI.run(["run"], cwd: root, env: {}, out: out, err: err)).to eq(0), err.string
      binary = File.join(root, "build/desktop/debug/demo")
      stdout, status = Open3.capture2(binary)
      expect(status.success?).to be true
      expect(stdout).to eq("Hello from demo!\n")
    end
  end
  it "builds and tests public library headers through native CMake usage requirements" do
    Dir.mktmpdir("feral public headers ") do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile")))
      editor.library("simulation")
      editor.link("demo", "simulation")
      editor.link("demo_smoke", "simulation")
      FileUtils.mkdir_p(File.join(root, "include/demo"))
      File.write(File.join(root, "include/demo/simulation.hpp"), <<~CPP)
        #pragma once
        namespace simulation { int answer(); }
      CPP
      File.write(File.join(root, "src/simulation/simulation.cpp"), <<~CPP)
        #include "demo/simulation.hpp"
        int simulation::answer() { return 42; }
      CPP
      %w[src/main.cpp tests/smoke.cpp].each do |path|
        File.write(File.join(root, path), <<~CPP)
          #include "demo/simulation.hpp"
          int main() { return simulation::answer() == 42 ? 0 : 1; }
        CPP
      end
      Feral::GitRepository.new(root).commit("Author library and consumers", paths: %w[
        include/demo/simulation.hpp src/simulation/simulation.cpp src/main.cpp tests/smoke.cpp
      ])
      [
        %w[cmake -S . -B build/native],
        %w[cmake --build build/native],
        %w[ctest --test-dir build/native --output-on-failure]
      ].each do |command|
        output, status = Open3.capture2e(*command, chdir: root)
        expect(status.success?).to be true, output
      end
    end
  end
end
