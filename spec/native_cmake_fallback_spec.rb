require "feral"
require "tmpdir"
require "stringio"

RSpec.describe "Manifest-free native CMake lifecycle" do
  around do |example|
    Dir.mktmpdir("feral-native-") do |root|
      @root = root
      example.run
    end
  end

  def cli(*args, cwd: @root, program: "feral", env: {})
    out, err = StringIO.new, StringIO.new
    result = Feral::CLI.run(args, cwd: cwd, program: program, env: env, out: out, err: err)
    [result, out.string, err.string]
  end

  def project(contents)
    File.write(File.join(@root, "CMakeLists.txt"), contents)
    File.write(File.join(@root, "main.cpp"), "int main() { return 0; }\n")
  end

  def resolver(cwd = @root, env = {})
    Feral::Context::AmbientResolver.new(cwd: cwd, env: env)
  end

  it "builds and tests a normal CMake project from a subdirectory without Git or Feralfile" do
    project(<<~CMAKE)
      cmake_minimum_required(VERSION 3.21)
      project(native_app LANGUAGES CXX)
      add_executable(unrelated_target main.cpp)
      enable_testing()
      add_test(NAME native_smoke COMMAND unrelated_target)
    CMAKE
    subdir = File.join(@root, "subdir")
    FileUtils.mkdir_p(subdir)
    invocation = resolver(subdir).resolve("build", {})
    expect(invocation.project.inferred?).to be(true)
    expect(invocation.project.path).to eq(File.join(@root, "CMakeLists.txt"))
    expect(invocation.configuration).to eq("debug")
    expect(cli("test", cwd: subdir).first).to eq(0)
    expect(cli("run").first).to eq(0)
    expect(cli("clean").first).to eq(0)
    expect(File.exist?(File.join(@root, "Feralfile"))).to be(false)
    expect(File.exist?(File.join(@root, ".feral"))).to be(false)
    expect(File.exist?(File.join(@root, ".git"))).to be(false)
  end

  it "builds a library-only CMake project and reports a native diagnostic when run has no executable" do
    project(<<~CMAKE)
      cmake_minimum_required(VERSION 3.21)
      project(native_library LANGUAGES CXX)
      add_library(unrelated_library STATIC main.cpp)
    CMAKE
    expect(cli("build").first).to eq(0)
    result, _, error = cli("run")
    expect(result).to eq(1)
    expect(error).to include("found none", "feral run --target NAME")
  end

  it "reports ambiguous executable names and permits an evaluated explicit target" do
    project(<<~CMAKE)
      cmake_minimum_required(VERSION 3.21)
      project(native_app LANGUAGES CXX)
      add_executable(one main.cpp)
      add_executable(two main.cpp)
    CMAKE
    result, _, error = cli("run")
    expect(result).to eq(1)
    expect(error).to include("one, two", "--target NAME")
    expect(cli("run", "--target", "two").first).to eq(0)
  end

  it "does not use a static parser to reject native CMake before attempting configure" do
    project("cmake_minimum_required(VERSION 3.21)\nproject(broken)\nmessage(FATAL_ERROR \"native failure\")\n")
    result, _, error = cli("build")
    expect(result).to eq(1)
    expect(error).to include("command failed: cmake")
    expect(error).not_to include("no Feralfile")
  end

  it "keeps manifest precedence and does not mask invalid metadata" do
    project("project(native)\n")
    File.write(File.join(@root, "Feralfile"), '{"schema":1,"name":"existing"}')
    expect(resolver.resolve("build", {}).project.inferred?).to be(false)
    expect(resolver.resolve("build", {}).project.name).to eq("existing")
    File.write(File.join(@root, "Feralfile"), "invalid")
    result, _, error = cli("build")
    expect(result).to eq(1)
    expect(error).to include("cannot read project")
  end

  it "supports explicit native paths and bare mode without consulting ambient state" do
    project("project(native)\n")
    native = File.join(@root, "CMakeLists.txt")
    context = resolver(@root, {"FERAL_PROJECT"=>native, "FERAL_CONFIGURATION"=>"release"}).resolve("build", {})
    expect(context.configuration).to eq("release")
    expect(context.bare_argv).to eq(["feral_bare", "build", "--project", native, "--configuration", "release"])
    expect(cli("status", "--project", native, "--configuration", "debug", program: "feral_bare")[1]).to include("native CMake")
    expect(cli("status", "--project", @root, "--configuration", "release", program: "feral_bare")[1]).to include("desktop/release")
    expect(cli("status", "--project", native, program: "feral_bare").first).to eq(1)
  end

  it "requires explicit adoption for mutating commands and does not create metadata" do
    project("project(native)\n")
    result, _, error = cli("use", "sdl3")
    expect(result).to eq(1)
    expect(error).to include("feral init")
    result, _, error = cli("activate", "debug", "--project", @root)
    expect(result).to eq(1)
    expect(error).to include("requires a Feralfile")
    expect(File.exist?(File.join(@root, "Feralfile"))).to be(false)
  end

  it "preserves dirty native Git work and does not write adoption files" do
    project("cmake_minimum_required(VERSION 3.21)\nproject(native_app LANGUAGES CXX)\nadd_executable(app main.cpp)\n")
    repository = Feral::GitRepository.new(@root)
    repository.init
    repository.commit("Native fixture", paths: %w[CMakeLists.txt main.cpp])
    source = File.join(@root, "main.cpp")
    File.write(source, "int main() { return 0; } // uncommitted edit\n")
    expect(cli("build").first).to eq(0)
    expect(File.read(source)).to include("uncommitted edit")
    expect(File.exist?(File.join(@root, "Feralfile"))).to be(false)
  end

  it "does not silently replace an explicitly missing project with an ambient CMake project" do
    project("project(native)\n")
    result, _, error = cli("status", "--project", File.join(@root, "missing", "Feralfile"))
    expect(result).to eq(1)
    expect(error).to include("cannot read project", "missing")
  end

  it "recognizes an already authored Android script contract without adopting the project" do
    project("project(native)\n")
    Feral::Android::REQUIRED.each do |relative|
      path = File.join(@root, relative)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "")
    end
    context = resolver.resolve("build", {configuration: "android"})
    calls = []
    Feral::Lifecycle.new(context, runner: ->(*argv) { calls << argv; true }).build
    expect(calls).to eq([["bash", "android/build-in-docker.sh"]])
    expect(File.exist?(File.join(@root, "Feralfile"))).to be(false)
  end
end
