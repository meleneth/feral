require "spec_helper"
require "yaml"

RSpec.describe "Engineering policies" do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      @project = Feral::Project.new(File.join(@root, "Feralfile"))
      @editor = Feral::ProjectEditor.new(@project)
      example.run
    end
  end

  it "applies first-party quality to existing and later libraries idempotently" do
    @editor.library("simulation")
    @editor.quality
    @editor.library("presentation")
    path = File.join(@root, "CMakeLists.txt")
    before = File.binread(path)
    @editor.quality
    expect(File.binread(path)).to eq(before)
    doc = CMake::AST.parse(before)
    expect(doc.commands(:feral_quality).map { |c| c.arguments.first.raw }).to eq(%w[demo demo_smoke simulation presentation])
    expect(CMake::AST.parse_file(File.join(@root, "cmake/FeralQuality.cmake")).commands(:target_compile_options)).not_to be_empty
  end

  it "requires the quality module for sanitizer and lint profiles" do
    invocation = Feral::Invocation.new(project: @project, configuration: "desktop-asan", command: "build")
    expect(invocation.configure_options).to eq(["-DFERAL_SANITIZER=address", "-DFERAL_CLANG_TIDY=OFF"])
    expect { Feral::Lifecycle.new(invocation).configure }.to raise_error(Feral::Error, /quality strict/)
  end

  it "scaffolds Docker and GitLab files without overwriting authored edits" do
    @editor.docker
    @editor.ci
    path = File.join(@root, ".gitlab-ci.yml")
    original = File.read(path)
    data = YAML.safe_load(original)
    expect(data["desktop"]["parallel"]["matrix"].length).to eq(3)
    expect(data["desktop"]["script"].first).to eq('export CMAKE_BUILD_PARALLEL_LEVEL=${CMAKE_BUILD_PARALLEL_LEVEL:-6}')
    expect(File.read(File.join(@root, "Dockerfile"))).to include('CMAKE_BUILD_PARALLEL_LEVEL=${CMAKE_BUILD_PARALLEL_LEVEL:-6}')
    File.write(path, original + "# custom\n")
    Feral::GitRepository.new(@root).commit("Customize CI", paths: [".gitlab-ci.yml"])
    @editor.ci
    expect(File.read(path)).to end_with("# custom\n")
    expect(File.read(File.join(@root, "Dockerfile"))).to include("ruby:4.0.10-trixie")
    expect(File.exist?(File.join(@root, ".github"))).to be false
  end

  it "exposes Dockerfile stages through DAST and preserves authored bytes" do
    @editor.docker
    path = File.join(@root, "Dockerfile")
    source = "# custom\r\n  fRoM debian:12 AS build  \r\nUSER root\r\n"
    File.binwrite(path, source)
    Feral::GitRepository.new(@root).commit("Customize Dockerfile", paths: ["Dockerfile"])
    @editor.docker
    expect(File.binread(path)).to eq(source.b)
    expect(@editor.docker_document.stages.map(&:name)).to eq(["build"])
    @editor.docker_base_image("build", "debian:trixie")
    @editor.docker_user("build", "1000:1000")
    expected = source.b.sub("debian:12", "debian:trixie").sub("root", "1000:1000")
    expect(File.binread(path)).to eq(expected)
    @editor.docker_user("build", "1000:1000")
    expect(File.binread(path)).to eq(expected)
  end

  it "refuses ambiguous Dockerfile mutations without changing source" do
    @editor.docker
    path = File.join(@root, "Dockerfile")
    source = "FROM scratch\nUSER root\nUSER nobody\n"
    File.binwrite(path, source)
    Feral::GitRepository.new(@root).commit("Customize Dockerfile", paths: ["Dockerfile"])
    expect { @editor.docker_user(0, "1000") }.to raise_error(DAST::CardinalityError)
    expect(File.binread(path)).to eq(source.b)
  end

  it "constructs the Debian container through the DAST vocabulary" do
    @editor.docker
    document = @editor.docker_document
    stage = document.stage(0)
    expect(stage.from.image.source).to eq("ruby:4.0.10-trixie")
    expect(stage.instructions.map(&:keyword)).to eq(%w[RUN WORKDIR COPY RUN CMD])
    runs = stage.instructions_of(DAST::Run)
    expect(runs.size).to eq(2)
    expect(runs.fetch(0).to_source).to start_with("RUN apt-get update && apt-get upgrade -y && apt-get install -y --no-install-recommends ")
    expect(runs.fetch(0).to_source).to include("libasound2-dev && apt-get clean && rm -rf /var/lib/apt/lists/*")
    expect(runs.fetch(1).to_source).to include("cmake --build build/container", "ctest --test-dir build/container")
    expect(JSON.parse(stage.instructions.last.to_source.sub(/\ACMD /, ""))).to eq(%w[ctest --test-dir build/container --output-on-failure --no-tests=error])
    source = document.to_source
    @editor.docker
    expect(@editor.docker_document.to_source).to eq(source)
  end

  it "installs Vulkan SDK and shaders before container generation" do
    @editor.library("renderer")
    @editor.use("vulkan", target: "renderer")
    @editor.docker
    @editor.ci
    cmake = File.read(File.join(@root, "CMakeLists.txt"))
    expect(cmake.scan("include(cmake/FeralVulkan.cmake)").length).to eq(1)
    expect(cmake.scan("feral_vulkan(renderer)").length).to eq(1)
    module_source = File.read(File.join(@root, "cmake/FeralVulkan.cmake"))
    expect(module_source).to include("find_package(Vulkan 1.2 REQUIRED COMPONENTS glslangValidator)",
      "target_link_libraries(${target} PUBLIC Vulkan::Vulkan)", "Vulkan::glslangValidator", "--target-env vulkan1.2")
    %w[Dockerfile .gitlab-ci.yml].each do |path|
      expect(File.read(File.join(@root, path))).to include("libvulkan-dev glslang-tools mesa-vulkan-drivers")
    end
    entry = Feral::Modules.fetch("vulkan")
    expect(Feral::ModuleInspection.new(@project).inspect(entry, target: "renderer").state).to eq("installed")
    expect(Feral::ModuleInspection.new(@project).inspect(entry, target: "demo").state).to eq("prerequisite")
  end

  it "migrates existing generated Vulkan build environments without overwriting authored content" do
    @editor.library("renderer")
    @editor.docker
    @editor.ci
    paths = %w[Dockerfile .gitlab-ci.yml]
    paths.each { |path| File.open(File.join(@root, path), "a") { |file| file.puts "# authored comment" } }
    Feral::GitRepository.new(@root).commit("Customize generated files", paths: paths)
    @editor.use("vulkan", target: "renderer")
    before = paths.map { |path| File.binread(File.join(@root, path)) }
    before.each do |source|
      expect(source).to include("libvulkan-dev glslang-tools mesa-vulkan-drivers")
      expect(source).to end_with("# authored comment\n")
    end
    @editor.use("vulkan", target: "renderer")
    @editor.use("vulkan", target: "demo")
    expect(paths.map { |path| File.binread(File.join(@root, path)) }).to eq(before)
    entry = Feral::Modules.fetch("vulkan")
    expect(Feral::ModuleInspection.new(@project).inspect(entry, target: "demo").state).to eq("installed")
  end

  it "refuses an ambiguous package-layer migration transactionally" do
    @editor.docker
    path = File.join(@root, "Dockerfile")
    custom = File.read(path).sub("libasound2-dev", "libasound2-dev curl")
    File.write(path, custom)
    Feral::GitRepository.new(@root).commit("Customize package layer", paths: ["Dockerfile"])
    before = File.binread(File.join(@root, "CMakeLists.txt"))
    expect { @editor.use("vulkan") }.to raise_error(Feral::Error, /customized Docker SDK/)
    expect(File.binread(path)).to eq(custom)
    expect(File.binread(File.join(@root, "CMakeLists.txt"))).to eq(before)
    expect(File.exist?(File.join(@root, "cmake/FeralVulkan.cmake"))).to be false
  end

end
