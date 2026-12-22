require "spec_helper"
require "open3"

RSpec.describe Feral::WindowsCrossBuild do
  def with_project
    Dir.mktmpdir("feral cross ") do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      project = Feral::Project.new(File.join(root, "Feralfile"))
      yield root, project
    end
  end

  def install(project)
    Feral::ProjectEditor.new(project).use("windows-amd64")
  end

  it "installs a documented, idempotent capability without changing native CMake" do
    with_project do |root, project|
      before = File.binread(File.join(root, "CMakeLists.txt"))
      entry = Feral::Modules.fetch("windows-amd64")
      expect(Feral::ModuleInspection.new(project).inspect(entry).state).to eq("available")
      2.times { install(project) }
      expect(File.binread(File.join(root, "CMakeLists.txt"))).to eq(before)
      expect(Open3.capture2("git", "-C", root, "rev-list", "--count", "HEAD").first.strip).to eq("2")
      expect(Feral::ModuleInspection.new(project).inspect(entry).state).to eq("installed")
      expect(File.read(File.join(root, "README.md"))).to include("feral cross-build")
      expect(File.read(File.join(root, described_class::DOCKERFILE))).to include("g++-mingw-w64-x86-64-posix")
      expect(File.read(File.join(root, described_class::TOOLCHAIN))).to include("set(CMAKE_SYSTEM_NAME Windows)", "set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)")
      File.delete(File.join(root, described_class::SCRIPT))
      expect(Feral::ModuleInspection.new(project).inspect(entry).state).to eq("incomplete")
    end
  end

  it "rejects conflicting files and rolls back its own writes" do
    with_project do |root, project|
      path = File.join(root, described_class::TOOLCHAIN)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "# authored\n")
      Feral::GitRepository.new(root).commit("Custom toolchain", paths: [described_class::TOOLCHAIN])
      expect { install(project) }.to raise_error(Feral::Error, /conflicting cross-build file/)
      expect(File.read(path)).to eq("# authored\n")
      expect(File.exist?(File.join(root, described_class::DOCKERFILE))).to be false
      expect { Feral::GitRepository.new(root).assert_clean! }.not_to raise_error
    end
  end

  it "dispatches a build-only lifecycle independently of the active native profile" do
    with_project do |root, project|
      invocation = Feral::Invocation.new(project: project, configuration: "debug", command: "cross-build")
      calls = []
      lifecycle = Feral::Lifecycle.new(invocation, runner: ->(*args) { calls << args; true })
      expect { lifecycle.cross_build }.to raise_error(Feral::Error, /use windows-amd64/)
      install(project)
      lifecycle.cross_build
      expect(calls).to eq([["bash", described_class::SCRIPT]])
      out = StringIO.new
      expect(Feral::CLI.run(%w[explain cross-build], cwd: root, env: {}, out: out)).to eq(0)
      expect(out.string).to include("feral_bare cross-build")
    end
  end

  it "runs the generated script with a cached image, user-owned output and isolated CMake build" do
    skip "Linux host required" unless RUBY_PLATFORM.include?("linux")
    with_project do |root, project|
      install(project)
      bin = File.join(File.dirname(root), "bin")
      FileUtils.mkdir_p(bin)
      log = File.join(bin, "docker.log")
      File.write(File.join(bin, "docker"), <<~'BASH')
        #!/usr/bin/env bash
        set -euo pipefail
        printf '%s\0' "$@" >> "$DOCKER_LOG"
        if [[ "$1" == build ]]; then
          [[ "${FAIL_BUILD:-0}" == 0 ]] || exit 23
          while [[ "$1" != --iidfile ]]; do shift; done
          printf 'sha256:fake\n' > "$2"
        else
          exit "${FAIL_RUN:-0}"
        fi
      BASH
      File.chmod(0755, File.join(bin, "docker"))
      env = {"PATH" => "#{bin}:#{ENV.fetch('PATH')}", "DOCKER_LOG" => log}
      script = File.join(root, described_class::SCRIPT)
      out, err, status = Open3.capture3(env, "bash", script, chdir: bin)
      expect(status.success?).to be(true), err
      expect(out).to include("build/windows/amd64-release/")
      args = File.binread(log).split("\0")
      expect(args).to include("build", "run", "linux/amd64", "sha256:fake", "#{Process.uid}:#{Process.gid}",
                              "type=bind,source=#{root},target=/workspace", File.join(root, "docker/windows-amd64"))
      command = args.last
      expect(command).to include("-DCMAKE_TOOLCHAIN_FILE=/workspace/#{described_class::TOOLCHAIN}",
                                "-DFERAL_DEPENDENCIES=SOURCE", "cmake --build /workspace/build/windows/amd64-release")
      expect(command).not_to include("ctest")
      File.delete(log)
      _, _, status = Open3.capture3(env.merge("FAIL_BUILD" => "1"), "bash", script)
      expect(status.exitstatus).to eq(23)
      expect(File.binread(log).split("\0")).not_to include("run")
      _, _, status = Open3.capture3(env.merge("FAIL_RUN" => "17"), "bash", script)
      expect(status.exitstatus).to eq(17)
    end
  end

  it "produces a genuine AMD64 PE32+ executable using Docker" do
    skip "set FERAL_TEST_WINDOWS_DOCKER=1 to run the Docker acceptance build" unless ENV["FERAL_TEST_WINDOWS_DOCKER"] == "1"
    with_project do |root, project|
      install(project)
      expect(Feral::CLI.run(%w[cross-build], cwd: root, env: {})).to eq(0)
      executable = File.binread(File.join(root, "build/windows/amd64-release/demo.exe"))
      expect(executable[0, 2]).to eq("MZ")
      header = executable[0x3c, 4].unpack1("V")
      expect(executable[header, 4]).to eq("PE\0\0")
      expect(executable[header + 4, 2].unpack1("v")).to eq(0x8664)
      expect(executable[header + 24, 2].unpack1("v")).to eq(0x20b)
      expect(File.stat(File.join(root, "build/windows/amd64-release/demo.exe")).uid).to eq(Process.uid)
      expect { Feral::GitRepository.new(root).assert_clean! }.not_to raise_error
    end
  end
end
