require "spec_helper"
require "open3"

RSpec.describe "C++ build parallelism" do
  it "defaults CMake builds to six jobs and respects the caller's environment" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      bin = File.join(dir, "bin")
      Dir.mkdir(bin)
      File.write(File.join(bin, "cmake"), <<~'SH')
        #!/bin/sh
        printf '%s %s\n' "$1" "$CMAKE_BUILD_PARALLEL_LEVEL" >> "$JOB_LOG"
      SH
      File.chmod(0755, File.join(bin, "cmake"))
      log = File.join(dir, "jobs")
      cli = File.expand_path("../exe/feral", __dir__)
      [nil, "", "2"].each do |level|
        env = {"CMAKE_BUILD_PARALLEL_LEVEL"=>level, "JOB_LOG"=>log, "PATH"=>"#{bin}:#{ENV.fetch('PATH')}"}
        FileUtils.mkdir_p(File.join(root, "build/desktop/desktop"))
        _, err, status = Open3.capture3(env, RbConfig.ruby, cli, "clean", "--configuration", "desktop", chdir: root)
        expect(status.success?).to be(true), err
      end
      expect(File.readlines(log, chomp: true)).to eq(["--build 6", "--build 6", "--build 2"])
    end
  end

  it "limits generated Gradle workers and native Ninja compile jobs" do
    files = Feral::Android.files("demo")
    expect(files.fetch(Feral::Android::DRIVER)).to include('CMAKE_BUILD_PARALLEL_LEVEL="${CMAKE_BUILD_PARALLEL_LEVEL:-6}"')
    expect(files.fetch("android/build-apk.sh")).to include('--max-workers="${CMAKE_BUILD_PARALLEL_LEVEL:-6}"')
    expect(files.fetch("android/app/build.gradle")).to include("CMAKE_JOB_POOLS=feral_compile=$jobs", "CMAKE_JOB_POOL_COMPILE=feral_compile")
  end

  {"windows-amd64"=>Feral::WindowsCrossBuild::SCRIPT, "browser"=>Feral::Browser::DRIVER}.each do |name, path|
    it "upgrades the unmodified #{name} driver and rejects customizations" do
      Dir.mktmpdir do |dir|
        root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
        editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile")))
        repo = Feral::GitRepository.new(root)
        editor.use(name)
        script = File.join(root, path)
        source = File.read(script)
        expect(source).to include('${CMAKE_BUILD_PARALLEL_LEVEL:-6}')
        legacy = source.lines.reject { |line| line.include?("CMAKE_BUILD_PARALLEL_LEVEL") }.join
        File.write(script, legacy)
        repo.commit("Use previous driver", paths: [path])
        editor.use(name)
        expect(File.read(script)).to eq(source)
        File.write(script, legacy + "# custom\n")
        repo.commit("Customize driver", paths: [path])
        expect { editor.use(name) }.to raise_error(Feral::Error, /conflicting/)
        expect(File.read(script)).to eq(legacy + "# custom\n")
      end
    end
  end
end
