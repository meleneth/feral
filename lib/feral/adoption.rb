module Feral
  # Static adoption never evaluates a native manifest or invokes a build tool.
  class Adoption
    def initialize(root)
      @root = File.realpath(root)
    end

    def run(language: nil, target: nil, dry_run: false)
      path = File.join(@root, Project::FILE)
      raise Error, "refusing symlink Feralfile" if File.symlink?(path)
      if File.exist?(path)
        Project.new(path)
        return path
      end
      detected = {"cpp"=>"CMakeLists.txt", "ruby"=>"Gemfile", "python"=>"pyproject.toml", "vue"=>"package.json"}
        .select { |_, file| File.file?(File.join(@root, file)) }.keys
      language ||= detected.one? ? detected.first : nil
      raise Error, "ambiguous or missing native manifest; specify language" unless detected.include?(language)
      name = File.basename(@root)
      runtime = {}
      if language == "cpp"
        doc = CMake::AST.parse_file(File.join(@root, "CMakeLists.txt"))
        projects = doc.commands(:project)
        native_name = projects.first&.arguments&.first&.raw
        name = native_name if native_name && Project::NAME.match?(native_name)
        targets = doc.commands(:add_executable).filter_map do |command|
          args = command.arguments.map(&:raw)
          args.first if Project::NAME.match?(args.first.to_s) && (args & %w[IMPORTED ALIAS]).empty?
        end.uniq
        target ||= targets.include?(name) ? name : (targets.one? ? targets.first : nil)
        runtime["default_target"] = target if target
      elsif target
        raise Error, "--target is only supported for CMake adoption"
      end
      raise Error, "invalid project name: #{name}" unless Project::NAME.match?(name)
      data = ProjectLayout.manifest(name, language)
      data["schema"] = 3
      data["runtime"] = runtime
      if language == "cpp"
        data["configurations"] = %w[debug release desktop]
        data["configurations"] << "android" if Android.installed?(@root)
        data["build"]["sources"] = %w[src source app].select { |p| File.directory?(File.join(@root, p)) }
        data["build"]["headers"] = %w[include inc].select { |p| File.directory?(File.join(@root, p)) }
        data["build"]["tests"] = %w[tests test spec].select { |p| File.directory?(File.join(@root, p)) }
      end
      self.class.validate!(data, ProjectLayout.manifest(name, language))
      content = JSON.pretty_generate(data) + "\n"
      return content if dry_run
      repository = GitRepository.new(@root)
      changes = {}
      repository.transaction("Adopt #{name} with Feral", changes: changes) do
        write_new(path, content, changes)
        ignore = File.join(@root, ".gitignore")
        raise Error, "refusing symlink .gitignore" if File.symlink?(ignore)
        original = File.file?(ignore) ? File.binread(ignore) : nil
        entries = ["/.feral/"]
        entries << "/build/" if language == "cpp"
        missing = entries - original.to_s.lines.map(&:strip)
        unless missing.empty?
          updated = original.to_s
          updated += "\n" unless updated.empty? || updated.end_with?("\n")
          updated += missing.join("\n") + "\n"
          changes[ignore] = [original, updated]
          File.binwrite(ignore, updated)
        end
      end
      path
    end

    def self.validate!(data, defaults)
      raise Error, "invalid adopted manifest keys" unless data.keys.sort == (defaults.keys + ["runtime"]).sort
      raise Error, "unsupported dependency layout" unless data["dependencies"] == defaults["dependencies"]
      build = data["build"]
      raise Error, "invalid build layout" unless build.is_a?(Hash) && build.keys.sort == defaults["build"].keys.sort
      flexible = data["language"] == "cpp" ? %w[root sources headers tests] : []
      (build.keys - flexible).each do |key|
        raise Error, "unsupported build hint #{key}" unless build[key] == defaults["build"][key]
      end
      flexible.each do |key|
        values = key == "root" ? [build[key]] : Array(build[key])
        raise Error, "invalid build hint #{key}" unless (key == "root" ? build[key].is_a?(String) : build[key].is_a?(Array)) &&
          values.all? { |value| safe_path?(value) }
      end
      runtime = data["runtime"]
      raise Error, "invalid runtime hints" unless runtime.is_a?(Hash) && (runtime.keys - %w[default_target working_directory arguments environment]).empty?
      if runtime.key?("default_target")
        raise Error, "invalid default target" unless runtime["default_target"].is_a?(String) && Project::NAME.match?(runtime["default_target"])
      end
      if runtime.key?("working_directory")
        raise Error, "invalid working directory" unless runtime["working_directory"] == "@artifact" || safe_path?(runtime["working_directory"], dot: true)
      end
      args = runtime.fetch("arguments", [])
      env = runtime.fetch("environment", {})
      raise Error, "invalid runtime arguments" unless args.is_a?(Array) && args.all? { |v| v.is_a?(String) && !v.include?("\0") }
      raise Error, "invalid runtime environment" unless env.is_a?(Hash) && env.all? { |k,v| k.match?(/\A[A-Za-z_][A-Za-z0-9_]*\z/) && v.is_a?(String) && !v.include?("\0") }
      raise Error, "runtime hints currently require CMake" if data["language"] != "cpp" && !runtime.empty?
    end

    def self.safe_path?(value, dot: false)
      value.is_a?(String) && !value.empty? && !value.include?("\0") &&
        !Pathname.new(value).absolute? &&
        (dot && value == "." || value.split("/").none? { |part| %w[. .. .git].include?(part) || part.empty? })
    end

    private

    def write_new(path, content, changes)
      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0644) { |f| f.write(content) }
      changes[path] = [nil, content]
    end
  end
end
