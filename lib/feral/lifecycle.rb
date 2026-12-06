module Feral
  class Lifecycle
    def initialize(invocation, runner: nil)
      @context = invocation
      @runner = runner || method(:execute)
    end

    def configure
      validate_policy!
      validate_profiling!
      CMake::AST::FileAPI.request(@context.build_dir)
      call(*@context.configure_prefix, "-S", @context.project.root, "-B", @context.build_dir,
           "-DCMAKE_BUILD_TYPE=#{@context.cmake_config}", *@context.configure_options)
      graph = CMake::AST::FileAPI.read(@context.build_dir)
      CMake::AST::Verification::Expectations.new
        .target(@context.project.name, type: "EXECUTABLE", sources: ["src/main.cpp"])
        .verify(graph, configuration: @context.cmake_config).verify!
    end

    def build
      configure
      call("cmake", "--build", @context.build_dir, "--config", @context.cmake_config)
    end

    def test
      require_desktop!("test")
      build
      call("ctest", "--test-dir", @context.build_dir, "-C", @context.cmake_config,
           "--output-on-failure", "--no-tests=error")
    end

    def run
      require_desktop!("run")
      build
      graph = CMake::AST::FileAPI.read(@context.build_dir)
      target = graph.configuration(@context.cmake_config).target(@context.project.name)
      raise Error, "expected one executable artifact" unless target.artifacts.length == 1
      executable = File.realpath(File.expand_path(target.artifacts.first, @context.build_dir))
      root = File.realpath(@context.build_dir)
      raise Error, "artifact escapes build directory" unless executable.start_with?(root + File::SEPARATOR)
      call(executable)
    end

    def check
      require_desktop!("check")
      test
    end

    def clean
      raise Error, "Android toolchain selection is not implemented yet" if @context.platform == "android"
      return unless File.exist?(@context.build_dir)
      call("cmake", "--build", @context.build_dir, "--config", @context.cmake_config, "--target", "clean")
    end

    private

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
      system(*argv, chdir: @context.project.root)
    end
  end
end
