require "spec_helper"
require "open3"
require "digest"

RSpec.describe "Native source tooling and migration" do
  def with_project
    Dir.mktmpdir("feral (native)+ ") do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      project = Feral::Project.new(File.join(root, "Feralfile"))
      yield root, project, Feral::ProjectEditor.new(project)
    end
  end

  def command!(*argv)
    output, status = Open3.capture2e(*argv)
    expect(status.success?).to be(true), "#{argv.inspect}\n#{output}"
    output
  end

  def tool?(name)
    ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { |dir| File.executable?(File.join(dir, name)) }
  end

  def restore_legacy(root, names)
    paths = names.map { |name| "cmake/#{Feral::SourceTools::NATIVE_MODULES.fetch(name)}.cmake" }
    paths << "tools/feral_coverage.rb" if names.include?("coverage")
    paths << "tools/feral_source_tool.rb" if (names & %w[clang-format clang-tidy]).any?
    paths.each do |relative|
      fixture = File.join(__dir__, "fixtures/legacy_source_tools", File.basename(relative))
      bytes = File.binread(fixture)
      expect(Digest::SHA256.hexdigest(bytes)).to eq(Feral::SourceTools::LEGACY_DIGESTS.fetch(relative))
      path = File.join(root, relative)
      FileUtils.mkdir_p(File.dirname(path))
      File.binwrite(path, bytes)
    end
    readme = File.join(root, "README.md")
    text = File.binread(readme)
    names.each do |name|
      text = text.sub(Feral::SourceTools::DESCRIPTIONS.fetch(name), Feral::SourceTools::LEGACY_DESCRIPTIONS.fetch(name))
    end
    File.binwrite(readme, text)
    Feral::GitRepository.new(root).commit("Legacy source-tool fixture", paths: paths + ["README.md"])
    paths
  end

  it "upgrades legacy coverage and the shared format/lint helper in clean, idempotent transactions" do
    with_project do |root, project, editor|
      names = %w[coverage clang-format clang-tidy]
      names.each { |name| editor.use(name) }
      restore_legacy(root, names)
      check = Feral::ModuleInspection.new(project)
      expect(check.inspect(Feral::Modules.fetch("coverage")).state).to eq("outdated")
      editor.use("coverage")
      expect(File.exist?(File.join(root, "tools/feral_coverage.rb"))).to be false
      editor.use("clang-format")
      expect(File.exist?(File.join(root, "tools/feral_source_tool.rb"))).to be false
      expect(File.binread(File.join(root, "cmake/FeralLint.cmake"))).to include("run-clang-tidy")
      editor.use("clang-tidy")
      names.each { |name| expect(Feral::ModuleInspection.new(project).inspect(Feral::Modules.fetch(name)).state).to eq("installed") }
      head = command!("git", "-C", root, "rev-parse", "HEAD")
      names.each { |name| editor.use(name) }
      expect(command!("git", "-C", root, "rev-parse", "HEAD")).to eq(head)
      expect(command!("git", "-C", root, "status", "--porcelain")).to eq("")
    end
  end

  it "does not delete customized legacy helpers or leave partially migrated modules" do
    with_project do |root, _, editor|
      editor.use("coverage")
      restore_legacy(root, ["coverage"])
      module_path = File.join(root, "cmake/FeralCoverage.cmake")
      original = File.binread(module_path)
      helper = File.join(root, "tools/feral_coverage.rb")
      File.open(helper, "a") { |file| file.puts "# Author customization" }
      Feral::GitRepository.new(root).commit("Customize helper", paths: ["tools/feral_coverage.rb"])
      expect { editor.use("coverage") }.to raise_error(Feral::Error, /customized/)
      expect(File.binread(module_path)).to eq(original)
      expect(File.binread(helper)).to include("# Author customization")
      expect(command!("git", "-C", root, "status", "--porcelain")).to eq("")
    end
  end

  it "restores an exact tracked deletion after a failed transaction" do
    with_project do |root, _, _|
      relative = "obsolete.txt"
      path = File.join(root, relative)
      File.binwrite(path, "generated\n")
      repository = Feral::GitRepository.new(root)
      repository.commit("Old generated artifact", paths: [relative])
      changes = {}
      expect do
        repository.transaction("Fail", changes: changes) do
          changes[path] = [File.binread(path), nil, File.stat(path).mode & 0777]
          File.delete(path)
          raise Feral::Error, "failed after deletion"
        end
      end.to raise_error(Feral::Error, "failed after deletion")
      expect(File.binread(path)).to eq("generated\n")
      expect(command!("git", "-C", root, "status", "--porcelain")).to eq("")
    end
  end

  it "builds and reruns real native coverage without a driver script" do
    skip "requires CMake, GCC, gcov and gcovr" unless %w[cmake g++ gcov gcovr].all? { |name| tool?(name) }
    with_project do |root, _, editor|
      editor.library("simulation")
      editor.link("demo_smoke", "simulation")
      editor.use("coverage")
      File.binwrite(File.join(root, "tests/smoke.cpp"), "namespace simulation { void placeholder(); }\nint main() { simulation::placeholder(); }\n")
      build = File.join(root, "build/coverage")
      command!("cmake", "-S", root, "-B", build, "-DCMAKE_BUILD_TYPE=Debug", "-DCMAKE_CXX_COMPILER=g++", "-DFERAL_COVERAGE=ON")
      command!("cmake", "--build", build, "--target", "coverage")
      xml = File.join(build, "coverage/cobertura.xml")
      expect(File.binread(xml)).to include("simulation.cpp")
      expect(File.file?(File.join(build, "coverage/index.html"))).to be true
      stale = File.join(build, "stale.gcda")
      File.binwrite(stale, "invalid stale counters")
      command!("cmake", "--build", build, "--target", "coverage")
      expect(File.exist?(stale)).to be false
      expect(File.binread(xml)).to include("simulation.cpp")
      expect(File.exist?(File.join(root, "tools/feral_coverage.rb"))).to be false
      # A caller cannot point the internal reset at the source directory.
      _, status = Open3.capture2e("cmake", "-DFERAL_COVERAGE_RESET_BUILD=#{root}", "-P", File.join(root, "cmake/FeralCoverage.cmake"))
      expect(status.success?).to be false
    end
  end

  it "formats and checks only first-party files using CMake targets" do
    skip "requires CMake and clang-format" unless %w[cmake clang-format].all? { |name| tool?(name) }
    with_project do |root, _, editor|
      editor.use("clang-format")
      main = File.join(root, "src/main.cpp")
      vendor = File.join(root, "vendor.cpp")
      bad = "int main(){return 0;}\n"
      File.binwrite(main, bad)
      File.binwrite(vendor, bad)
      build = File.join(root, "build/native")
      command!("cmake", "-S", root, "-B", build)
      _, status = Open3.capture2e("cmake", "--build", build, "--target", "format-check")
      expect(status.success?).to be false
      command!("cmake", "--build", build, "--target", "format")
      command!("cmake", "--build", build, "--target", "format-check")
      expect(File.binread(main)).not_to eq(bad)
      expect(File.binread(vendor)).to eq(bad)
    end
  end

  it "runs the standard LLVM compilation-database runner through the native lint target" do
    skip "requires CMake and LLVM 19+ run-clang-tidy" unless tool?("cmake") &&
      %w[run-clang-tidy run-clang-tidy-19].any? { |name| tool?(name) }
    with_project do |root, _, editor|
      editor.use("clang-tidy")
      File.binwrite(File.join(root, "src/main.cpp"), "int main() { return 0; }\n")
      build = File.join(root, "build/native")
      command!("cmake", "-S", root, "-B", build)
      output = command!("cmake", "--build", build, "--target", "lint")
      expect(output).to include("main.cpp")
      expect(File.exist?(File.join(root, "tools/feral_source_tool.rb"))).to be false
    end
  end
end
