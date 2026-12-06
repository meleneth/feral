module Feral
  class CMakeInterrogation
    def initialize(context, runner: nil)
      @context = context
      @runner = runner || ->(*args) { system(*args, chdir: context.project.root) }
    end

    def run
      raise Error, "CMake interrogation requires a C++ project" unless @context.project.language == "cpp"
      options = @context.configure_options
      directory = @context.build_dir
      CMake::AST::FileAPI.request(directory)
      args = [*@context.configure_prefix, "-S", @context.project.root, "-B", directory,
              "-DCMAKE_BUILD_TYPE=#{@context.cmake_config}", *options]
      raise Error, "CMake interrogation failed; no evaluated results published" unless @runner.call(*args)
      graph = CMake::AST::FileAPI.read(directory)
      unless File.realpath(graph.source_dir) == File.realpath(@context.project.root) &&
             File.realpath(graph.build_dir) == File.realpath(directory)
        raise Error, "CMake reply belongs to a different project or build directory"
      end
      graph.configuration(@context.cmake_config)
    end
  end
end
