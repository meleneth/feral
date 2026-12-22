require "spec_helper"
require "open3"

RSpec.describe "Browser and release capabilities" do
  def with_project
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      yield root, Feral::Project.new(File.join(root, "Feralfile"))
    end
  end

  it "installs and inspects both modules idempotently" do
    with_project do |root, project|
      %w[browser release].each do |name|
        entry = Feral::Modules.fetch(name)
        expect(Feral::ModuleInspection.new(project).inspect(entry).state).to eq("available")
        2.times { Feral::ProjectEditor.new(project).use(name) }
        updated = Feral::Project.new(project.path)
        expect(Feral::ModuleInspection.new(updated).inspect(entry).state).to eq("installed")
      end
      expect(Open3.capture2("git", "-C", root, "rev-list", "--count", "HEAD").first.strip).to eq("3")
      expect(File.read(File.join(root, "CMakeLists.txt"))).to include("feral_browser(demo)")
      expect(Feral::Project.new(project.path).configurations).to include("browser-release")
    end
  end

  it "creates stable archives and rejects changed bytes under the same version" do
    skip "Python 3.11+ required" unless system("python3", "-c", "import hashlib; assert hasattr(hashlib, 'file_digest')", out: File::NULL, err: File::NULL)
    with_project do |root, project|
      Feral::ProjectEditor.new(project).use("release")
      FileUtils.mkdir_p(File.join(root, "build/web"))
      File.write(File.join(root, "build/web/index.html"), "hello")
      config = {"schema"=>1, "name"=>"demo", "version"=>"1.0", "artifacts"=>[
        {"platform"=>"browser", "architecture"=>"wasm32", "source"=>"build/web", "format"=>"zip"}
      ]}
      File.write(File.join(root, Feral::ReleasePackaging::MANIFEST), JSON.generate(config))
      argv = ["python3", Feral::ReleasePackaging::SCRIPT]
      _, err, status = Open3.capture3(*argv, chdir: root)
      expect(status.success?).to be(true), err
      output = File.join(root, "build/releases/demo/1.0")
      bytes = File.binread(File.join(output, "demo-1.0-browser-wasm32.zip"))
      expect(Open3.capture3(*argv, chdir: root).last.success?).to be(true)
      File.write(File.join(root, "build/web/index.html"), "changed")
      expect(Open3.capture3(*argv, chdir: root).last.success?).to be(false)
      expect(File.binread(File.join(output, "demo-1.0-browser-wasm32.zip"))).to eq(bytes)
    end
  end

  it "builds real browser artifacts without Feralfile or Feral" do
    skip "set FERAL_TEST_BROWSER=1 with activated emsdk" unless ENV["FERAL_TEST_BROWSER"] == "1"
    with_project do |root, project|
      Feral::ProjectEditor.new(project).use("browser")
      File.delete(project.path)
      _, err, status = Open3.capture3("bash", Feral::Browser::DRIVER, "Release", chdir: root)
      expect(status.success?).to be(true), err
      wasm = File.binread(File.join(root, "build/browser/browser-release/web/index.wasm"))
      expect(wasm.byteslice(0, 4)).to eq("\x00asm".b)
      expect(system("ctest", "--test-dir", File.join(root, "build/browser/browser-release"), "--output-on-failure", "--no-tests=error")).to be(true)
    end
  end
end
