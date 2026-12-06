require "spec_helper"
require "open3"

RSpec.describe "Debian package module" do
  it "installs one documented logical commit and produces a native package" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      project = Feral::Project.new(File.join(root, "Feralfile"))
      editor = Feral::ProjectEditor.new(project)
      2.times { editor.use("deb") }
      history, status = Open3.capture2("git", "-C", root, "rev-list", "--count", "HEAD")
      expect(status.success?).to be true
      expect(history.strip).to eq("2")
      expect(Feral::ModuleInspection.new(project).inspect(Feral::Modules.fetch("deb")).state).to eq("installed")
      expect(File.read(File.join(root, "README.md"))).to include("feral package")
      skip "dpkg tooling unavailable" unless system("dpkg-deb", "--version", out: File::NULL, err: File::NULL) &&
        system("dpkg-shlibdeps", "--version", out: File::NULL, err: File::NULL)
      path = File.join(root, "packaging/debian/metadata.cmake")
      File.write(path, File.read(path).sub("CHANGE-ME", "Test Maintainer <test@example.invalid>"))
      Feral::GitRepository.new(root).commit("Set package maintainer", paths: ["packaging/debian/metadata.cmake"])
      expect(Feral::CLI.run(["package"], cwd: root, env: {})).to eq(0)
      packages = Dir.glob(File.join(root, "build/desktop/release/packages/*.deb"))
      expect(packages.length).to eq(1)
      fields, status = Open3.capture2("dpkg-deb", "--field", packages.first, "Package")
      expect(status.success?).to be true
      expect(fields.strip).to eq("demo")
      listing, status = Open3.capture2("dpkg-deb", "--contents", packages.first)
      expect(status.success?).to be true
      expect(listing).to include("./usr/bin/demo")
      expect(listing).not_to include("demo_smoke")
    end
  end
end
