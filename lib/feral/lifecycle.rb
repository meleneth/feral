module Feral
  class Lifecycle
    def initialize(invocation, runner: nil)
      @context = invocation
      @runner = runner || method(:execute)
    end

    def configure
      if @context.platform == "android"
        raise Error, "Android configuration is managed by Gradle; run feral build --configuration android"
      end
      require_module!("FeralBrowser", "browser") if @context.platform == "browser"
      validate_policy!
      validate_profiling!
      require_module!("FeralCoverage", "coverage") if @context.configuration == "desktop-coverage"
      CMake::AST::FileAPI.request(@context.build_dir)
      call(*@context.configure_prefix, "-S", @context.project.root, "-B", @context.build_dir,
           "-DCMAKE_BUILD_TYPE=#{@context.cmake_config}", *@context.configure_options)
      unless @context.project.native_layout?
        graph = CMake::AST::FileAPI.read(@context.build_dir)
        CMake::AST::Verification::Expectations.new
          .target(@context.project.name, type: "EXECUTABLE", sources: ["src/main.cpp"])
          .verify(graph, configuration: @context.cmake_config).verify!
      end
    end

    def build
      if @context.platform == "android"
        raise Error, "run feral use android first" unless Android.installed?(@context.project.root)
        return call("bash", Android::DRIVER)
      end
      configure
      call("cmake", "--build", @context.build_dir, "--config", @context.cmake_config)
    end

    def test
      require_desktop!("test") unless @context.platform == "browser"
      build
      call("ctest", "--test-dir", @context.build_dir, "-C", @context.cmake_config,
           "--output-on-failure", "--no-tests=error")
    end

    def run
      if @context.platform == "browser"
        raise Error, "browser run not implemented without the browser module; run feral use browser" unless module_installed?("FeralBrowser")
        build
        return call("bash", Browser::SERVER, @context.cmake_config)
      end
      require_desktop!("run")
      build
      graph = CMake::AST::FileAPI.read(@context.build_dir)
      configuration = graph.configuration(@context.cmake_config)
      if @context.project.inferred? && !@context.target
        executables = configuration.targets.select { |target| target.type == "EXECUTABLE" }
        if executables.length != 1
          names = executables.map(&:name).sort
          raise Error, "expected one executable in #{@context.project.root}, found #{names.empty? ? 'none' : names.join(', ')}; use feral run --target NAME"
        end
        target = executables.first
      else
        target = configuration.target(@context.primary_target)
      end
      raise Error, "target #{target.name} is #{target.type}, not an executable" unless target.type == "EXECUTABLE"
      raise Error, "expected one executable artifact" unless target.artifacts.length == 1
      executable = File.realpath(File.expand_path(target.artifacts.first, @context.build_dir))
      root = File.realpath(@context.build_dir)
      raise Error, "artifact escapes build directory" unless executable.start_with?(root + File::SEPARATOR)
      if @context.project.native_layout?
        hint = @context.project.runtime
        working = hint.fetch("working_directory", ".")
        directory = working == "@artifact" ? File.dirname(executable) : File.realpath(File.join(@context.project.root, working))
        root = @context.project.root
        raise Error, "runtime directory escapes project" unless directory == root || directory.start_with?(root + File::SEPARATOR)
        argv = [executable, *hint.fetch("arguments", [])]
        raise Error, "command failed: #{argv.shelljoin}" unless system(hint.fetch("environment", {}), *argv, chdir: directory)
      else
        call(executable)
      end
    end

    def cross_build
      # This command selects its own isolated Windows Release build, like package.
      script = WindowsCrossBuild::SCRIPT
      installed = WindowsCrossBuild::FILES.all? do |path|
        full = File.join(@context.project.root, path)
        File.file?(full) && File.realpath(full) == full
      end
      raise Error, "run feral use windows-amd64 first" unless installed
      call("bash", script)
    end

    def release
      raise Error, "run feral use release first" unless ReleasePackaging::FILES.all? { |path| File.file?(File.join(@context.project.root, path)) }
      call("python3", ReleasePackaging::SCRIPT)
    end

    def package
      require_desktop!("package")
      require_module!("FeralDeb", "deb")
      context = Invocation.new(project: @context.project, configuration: "release", command: "package")
      self.class.new(context, runner: @runner).build
      call("cmake", "--build", context.build_dir, "--config", "Release", "--target", "deb")
    end

    def coverage
      require_desktop!("coverage")
      require_module!("FeralCoverage", "coverage")
      context = Invocation.new(project: @context.project, configuration: "desktop-coverage", command: "coverage")
      lifecycle = self.class.new(context, runner: @runner)
      lifecycle.configure
      call("cmake", "--build", context.build_dir, "--config", context.cmake_config, "--target", "coverage")
    end

    def format
      source_tool("format", "FeralFormat", "clang-format")
    end

    def format_check
      source_tool("format-check", "FeralFormat", "clang-format")
    end

    def lint
      source_tool("lint", "FeralLint", "clang-tidy")
    end

    def check
      require_desktop!("check")
      format_check if module_installed?("FeralFormat")
      lint if module_installed?("FeralLint")
      test
    end

    def clean
      raise Error, "Android clean is Gradle-managed; clean using the Android project tools" if @context.platform == "android"
      return unless File.exist?(@context.build_dir)
      call("cmake", "--build", @context.build_dir, "--config", @context.cmake_config, "--target", "clean")
    end

    private

    def source_tool(target, module_name, recipe)
      require_desktop!(target)
      require_module!(module_name, recipe)
      configure
      call("cmake", "--build", @context.build_dir, "--config", @context.cmake_config, "--target", target)
    end

    def module_installed?(name)
      relative = "cmake/#{name}.cmake"
      return false unless File.file?(File.join(@context.project.root, relative))
      document = CMake::AST.parse_file(File.join(@context.project.root, "CMakeLists.txt"))
      document.nodes.grep(CMake::AST::Command).any? do |node|
        node.name.casecmp?("include") && node.arguments.first&.raw == relative
      end
    end

    def require_module!(name, recipe)
      raise Error, "run feral use #{recipe} first" unless module_installed?(name)
    end

    def validate_profiling!
      return unless @context.configuration == "desktop-tracy"
      document = CMake::AST.parse_file(File.join(@context.project.root, "CMakeLists.txt"))
      included = document.nodes.grep(CMake::AST::Command).any? do |node|
        node.name.casecmp?("include") && node.arguments.first&.raw == "cmake/FeralTracy.cmake"
      end
      unless included && File.file?(File.join(@context.project.root, "cmake/FeralTracy.cmake"))
        raise Error, "run feral use tracy before activating the profiling build"
      end
    end

    def validate_policy!
      return unless %w[desktop-asan desktop-ubsan desktop-tsan desktop-lint].include?(@context.configuration)
      path = File.join(@context.project.root, "cmake/FeralQuality.cmake")
      raise Error, "run feral quality strict before using this profile" unless File.file?(path)
      document = CMake::AST.parse_file(File.join(@context.project.root, "CMakeLists.txt"))
      included = document.nodes.grep(CMake::AST::Command).any? do |node|
        node.name.casecmp?("include") && node.arguments.first&.raw == "cmake/FeralQuality.cmake"
      end
      raise Error, "quality module is not included in the top-level CMake file" unless included
    end

    def require_desktop!(operation)
      raise Error, "#{operation} is not implemented for #{@context.platform}" unless @context.platform == "desktop"
    end

    def call(*argv)
      raise Error, "command failed: #{argv.shelljoin}" unless @runner.call(*argv)
    end

    def execute(*argv)
      env = {}
      if %w[cmake emcmake].include?(argv.first) && ENV["CMAKE_BUILD_PARALLEL_LEVEL"].to_s.empty?
        env["CMAKE_BUILD_PARALLEL_LEVEL"] = DEFAULT_BUILD_JOBS.to_s
      end
      system(env, *argv, chdir: @context.project.root)
    end
  end
end
