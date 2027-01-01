require_relative "dependency_versions"

module Feral
  class Generator
    def create(name, destination, language: "cpp")
      raise Error, "unknown project language" unless Project::LANGUAGES.include?(language)
      raise Error, "invalid project name" unless Project::NAME.match?(name)
      root = File.expand_path(destination)
      raise Error, "destination exists: #{root}" if File.exist?(root) || File.symlink?(root)
      Dir.mkdir(root)
      @written = []
      begin
        write(root, Project::FILE, JSON.pretty_generate(ProjectLayout.manifest(name, language)) + "\n")
        write(root, ".gitignore", "/build/\n/.feral/\n")
        if language != "cpp"
          @written.concat(Languages.fetch(language).scaffold(root, name))
          finish(root, name, language)
          return root
        end
        write(root, "src/main.cpp", "#include <iostream>\nint main() { std::cout << \"Hello from #{name}!\\n\"; }\n")
        write(root, "tests/smoke.cpp", "int main() { return 0; }\n")
        document = CMake::AST::Document.new
        document.append_command(:cmake_minimum_required, "VERSION", DependencyVersions::CMAKE_MINIMUM)
        document.append_command(:project, name, "LANGUAGES", "CXX")
        document.append_command(:set, "CMAKE_CXX_STANDARD", "20")
        document.append_command(:set, "CMAKE_CXX_STANDARD_REQUIRED", "ON")
        document.append_command(:set, "CMAKE_CXX_EXTENSIONS", "OFF")
        document.append_command(:set, "CMAKE_EXPORT_COMPILE_COMMANDS", "ON")
        document.append_command(:add_executable, name, "src/main.cpp")
        document.append_command(:enable_testing)
        document.append_command(:add_executable, "#{name}_smoke", "tests/smoke.cpp")
        document.append_block(<<~CMAKE)
          if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
            target_compile_options(#{name} PRIVATE -Wall -Wextra -Wpedantic -Werror)
            target_compile_options(#{name}_smoke PRIVATE -Wall -Wextra -Wpedantic -Werror)
          endif()
        CMAKE
        document.append_command(:add_test, "NAME", "#{name}_smoke", "COMMAND", "#{name}_smoke")
        write(root, "CMakeLists.txt", document.to_source)
        finish(root, name, language)
      rescue StandardError
        FileUtils.remove_entry_secure(root)
        raise
      end
      root
    end

    private

    def finish(root, name, language)
      write(root, "README.md", Documentation.bootstrap(name, language))
      repository = GitRepository.new(root)
      repository.init
      repository.commit("Bootstrap #{language} project #{name}", paths: @written)
    end

    def write(root, path, content)
      file = File.join(root, path)
      FileUtils.mkdir_p(File.dirname(file))
      File.binwrite(file, content)
      @written << path
    end
  end
end
