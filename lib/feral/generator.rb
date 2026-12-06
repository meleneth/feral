module Feral
  class Generator
    def create(name, destination, language: "cpp")
      raise Error, "unknown project language" unless Project::LANGUAGES.include?(language)
      raise Error, "invalid project name" unless Project::NAME.match?(name)
      root = File.expand_path(destination)
      raise Error, "destination exists: #{root}" if File.exist?(root) || File.symlink?(root)
      Dir.mkdir(root)
      begin
        write(root, Project::FILE, JSON.pretty_generate({"schema"=>1, "name"=>name, "language"=>language}) + "\n")
        write(root, ".gitignore", "/build/\n/.feral/\n")
        if language != "cpp"
          Languages.fetch(language).scaffold(root, name)
          return root
        end
        write(root, "src/main.cpp", "#include <iostream>\nint main() { std::cout << \"Hello from #{name}!\\n\"; }\n")
        write(root, "tests/smoke.cpp", "int main() { return 0; }\n")
        document = CMake::AST::Document.new
        document.append_command(:cmake_minimum_required, "VERSION", "3.24")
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
        document.write(File.join(root, "CMakeLists.txt"))
      rescue StandardError
        FileUtils.remove_entry_secure(root)
        raise
      end
      root
    end

    private

    def write(root, path, content)
      file = File.join(root, path)
      FileUtils.mkdir_p(File.dirname(file))
      File.binwrite(file, content)
    end
  end
end
