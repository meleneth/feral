require "spec_helper"

RSpec.describe "Named platform profiles" do
  it "resolves a profile into a platform and separate build directory" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      project = Feral::Project.new(File.join(root, "Feralfile"))
      project.activate("browser")
      invocation = Feral::Context::AmbientResolver.new(cwd: root, env: {}).resolve("build", {})
      expect(invocation.platform).to eq("browser")
      expect(invocation.configure_prefix).to eq(%w[emcmake cmake])
      expect(invocation.build_dir).to eq(File.join(root, "build/browser/browser"))
      expect(invocation.cmake_config).to eq("Debug")
      expect { Feral::Lifecycle.new(invocation).run }.to raise_error(Feral::Error, /not implemented/)
    end
  end

  it "never silently substitutes a native toolchain for Android" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      project = Feral::Project.new(File.join(root, "Feralfile"))
      invocation = Feral::Invocation.new(project: project, configuration: "android", command: "build")
      expect { invocation.configure_options }.to raise_error(Feral::Error, /not implemented/)
    end
  end
end
