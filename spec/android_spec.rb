require "spec_helper"
require "open3"

RSpec.describe Feral::Android do
  it "generates a standalone native APK project and leaves desktop CMake intact" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      project = Feral::Project.new(File.join(root, "Feralfile"))
      before = File.binread(File.join(root, "CMakeLists.txt"))
      editor = Feral::ProjectEditor.new(project)
      2.times { editor.use("android") }
      expect(File.binread(File.join(root, "CMakeLists.txt"))).to eq(before)
      expect(Open3.capture2("git", "-C", root, "rev-list", "--count", "HEAD").first.strip).to eq("2")
      expect(Feral::ModuleInspection.new(project).inspect(Feral::Modules.fetch("android")).state).to eq("installed")
      expect(File.read(File.join(root, "android/app/build.gradle"))).to include("ndkVersion '28.2.13676358'", "targets 'main'")
      expect(File.read(File.join(root, "android/native/CMakeLists.txt"))).to include("add_library(main SHARED main.cpp)")
      calls = []
      context = Feral::Invocation.new(project: project, configuration: "android", command: "build")
      Feral::Lifecycle.new(context, runner: ->(*args) { calls << args; true }).build
      expect(calls).to eq([["bash", "android/build-in-docker.sh"]])
      %w[android/build-apk.sh android/build-in-docker.sh].each do |script|
        expect(system("bash", "-n", File.join(root, script))).to be(true)
      end
      expect(Feral::GitRepository.new(root).assert_clean!).to be_nil
    end
  end

  it "recognizes existing Android builds on adoption and preserves all native files" do
    Dir.mktmpdir do |root|
      repo = Feral::GitRepository.new(root)
      repo.init
      File.write(File.join(root, "CMakeLists.txt"), "project(legacy)\nadd_executable(legacy main.cpp)\n")
      described_class::REQUIRED.each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), "# existing\n")
      end
      repo.commit("Existing build", paths: ["CMakeLists.txt", *described_class::REQUIRED])
      expect(Feral::CLI.run(%w[init --cpp --target legacy], cwd: root, env: {})).to eq(0)
      project = Feral::Project.new(File.join(root, "Feralfile"))
      expect(project.configurations).to include("android")
      Feral::ProjectEditor.new(project).use("android")
      described_class::REQUIRED.each { |path| expect(File.read(File.join(root, path))).to eq("# existing\n") }
    end
  end

  it "rejects incomplete authored Android projects without overwriting them" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      FileUtils.mkdir_p(File.join(root, "android"))
      File.write(File.join(root, "android/build.gradle"), "custom\n")
      Feral::GitRepository.new(root).commit("Custom Gradle", paths: ["android/build.gradle"])
      project = Feral::Project.new(File.join(root, "Feralfile"))
      expect { Feral::ProjectEditor.new(project).use("android") }.to raise_error(Feral::Error, /incomplete/)
      expect(File.read(File.join(root, "android/build.gradle"))).to eq("custom\n")
    end
  end

  it "builds an APK directly from a fresh clone without invoking Feral" do
    skip "set FERAL_TEST_ANDROID_DOCKER=1 for a real SDK build" unless ENV["FERAL_TEST_ANDROID_DOCKER"] == "1"
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile"))).use("android")
      clone = File.join(dir, "fresh")
      expect(system("git", "clone", root, clone)).to be(true)
      # The standalone script neither reads Feralfile nor runs the gem.
      File.delete(File.join(clone, "Feralfile"))
      expect(system("bash", "android/build-in-docker.sh", chdir: clone)).to be(true)
      apk = File.join(clone, "android/app/build/outputs/apk/debug/app-debug.apk")
      expect(File.size(apk)).to be > 0
      expect(File.binread(apk, 4)).to eq("PK\x03\x04".b)
    end
  end
end
