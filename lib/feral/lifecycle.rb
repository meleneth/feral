module Feral
  class Lifecycle
    def initialize(invocation, runner: nil)
      @context = invocation
      @runner = runner || method(:execute)
    end

    def configure
      CMake::AST::FileAPI.request(@context.build_dir)
      call("cmake", "-S", @context.project.root, "-B", @context.build_dir,
           "-DCMAKE_BUILD_TYPE=#{@context.cmake_config}")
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
      build
      call("ctest", "--test-dir", @context.build_dir, "-C", @context.cmake_config,
           "--output-on-failure", "--no-tests=error")
    end

    def run
      build
      graph = CMake::AST::FileAPI.read(@context.build_dir)
      target = graph.configuration(@context.cmake_config).target(@context.project.name)
      raise Error, "expected one executable artifact" unless target.artifacts.length == 1
      executable = File.realpath(File.expand_path(target.artifacts.first, @context.build_dir))
      root = File.realpath(@context.build_dir)
      raise Error, "artifact escapes build directory" unless executable.start_with?(root + File::SEPARATOR)
      call(executable)
    end

    def clean
      return unless File.exist?(@context.build_dir)
      call("cmake", "--build", @context.build_dir, "--config", @context.cmake_config, "--target", "clean")
    end

    private

    def call(*argv)
      raise Error, "command failed: #{argv.shelljoin}" unless @runner.call(*argv)
    end

    def execute(*argv)
      system(*argv, chdir: @context.project.root)
    end
  end
end
