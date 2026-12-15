require "spec_helper"
require "open3"

RSpec.describe "Animation and profiling dependency resolution" do
  it "builds the editor output with installed, missing and fallback providers" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile")))
      editor.use("ozz")
      editor.use("tracy")
      File.write(File.join(root, "src/main.cpp"), <<~CPP)
        #ifndef TRACY_ONLY_LOCALHOST
        #error wrong client
        #endif
        int main() { return 0; }
      CPP
      options = ["-DFERAL_TRACY=ON"]
      {"ozz" => ["ozz_animation", "FERAL_OZZ"], "TracyLocal" => ["TracyLocal::Client", "FERAL_TRACY_SRC"]}.each do |pkg, (target, content)|
        path = File.join(dir, pkg)
        Dir.mkdir(path)
        options << "-D#{pkg}_DIR=#{path}" << "-DFETCHCONTENT_SOURCE_DIR_#{content}=#{path}"
        File.write("#{path}/#{pkg}ConfigVersion.cmake", "set(PACKAGE_VERSION_EXACT TRUE)\nset(PACKAGE_VERSION_COMPATIBLE TRUE)\n")
        File.write("#{path}/#{pkg}Config.cmake", "add_library(#{target} INTERFACE IMPORTED)\n" +
          (pkg == "ozz" ? "" : "target_compile_definitions(#{target} INTERFACE TRACY_ONLY_LOCALHOST)\n"))
        File.write("#{path}/CMakeLists.txt", pkg == "ozz" ? "add_library(ozz_animation INTERFACE)\n" : <<~CMAKE)
          add_library(client INTERFACE)
          if(TRACY_ONLY_LOCALHOST AND TRACY_NO_BROADCAST AND TRACY_NO_SYSTEM_TRACING)
            target_compile_definitions(client INTERFACE TRACY_ONLY_LOCALHOST)
          endif()
          add_library(Tracy::TracyClient ALIAS client)
        CMAKE
      end
      %w[SYSTEM AUTO SOURCE missing].each do |mode|
        build = File.join(dir, mode)
        args = options + ["-DFERAL_DEPENDENCIES=#{mode == 'missing' ? 'SYSTEM' : mode}"]
        args << "-DCMAKE_DISABLE_FIND_PACKAGE_TracyLocal=ON" if %w[AUTO missing].include?(mode)
        log, status = Open3.capture2e("cmake", "-S", root, "-B", build, *args)
        if mode == "missing"
          expect(status).not_to be_success
          expect(log.squeeze(" ")).to include("localhost-only")
          next
        end
        expect(status).to be_success, log
        expect(log.squeeze(" ")).to include("TracyLocal #{mode == 'SYSTEM' ? 'SYSTEM' : 'SOURCE'}", "ozz #{mode == 'SOURCE' ? 'SOURCE' : 'SYSTEM'}")
        expect(system("cmake", "--build", build)).to be(true)
      end
    end
  end
end
