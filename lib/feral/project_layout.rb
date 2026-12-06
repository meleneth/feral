module Feral
  module ProjectLayout
    def self.defaults(language)
      case language
      when "cpp"
        {
          "dependencies" => {"manager"=>"cmake", "manifest"=>"CMakeLists.txt", "mechanisms"=>%w[FetchContent find_package]},
          "build" => {"system"=>"cmake", "root"=>"build", "partition"=>%w[platform configuration],
                      "sources"=>"src", "headers"=>"include", "tests"=>"tests",
                      "library_convention"=>"static", "object_layout"=>"cmake-managed",
                      "generated_content"=>"content", "generators"=>"tools"}
        }
      when "ruby"
        {
          "dependencies"=>{"manager"=>"bundler", "manifest"=>"Gemfile", "lockfile"=>"Gemfile.lock"},
          "build"=>{"system"=>"bundler", "sources"=>"lib", "tests"=>"spec", "entrypoint"=>"app.rb",
                    "dependency_installation"=>"bundler-managed", "coverage"=>"coverage"}
        }
      when "python"
        {
          "dependencies"=>{"manager"=>"uv", "manifest"=>"pyproject.toml", "lockfile"=>"uv.lock", "environment"=>".venv"},
          "build"=>{"system"=>"hatchling", "sources"=>"src", "tests"=>"tests", "entrypoint"=>"application",
                    "distribution"=>"dist", "coverage"=>"htmlcov"}
        }
      when "vue"
        {
          "dependencies"=>{"manager"=>"pnpm", "manifest"=>"package.json", "lockfile"=>"pnpm-lock.yaml", "installation"=>"node_modules"},
          "build"=>{"system"=>"vite", "sources"=>"src", "tests"=>"tests", "entrypoint"=>"src/main.ts",
                    "distribution"=>"dist", "coverage"=>"coverage"}
        }
      else
        raise Error, "unknown project language"
      end
    end

    def self.manifest(name, language)
      configurations = language == "cpp" ? Project::CONFIGS : ["default"]
      {"schema"=>2, "name"=>name, "language"=>language,
       "configurations"=>configurations, "default_configuration"=>configurations.first}.merge(defaults(language))
    end

    def self.freeze_tree(value)
      case value
      when Hash then value.each { |key, item| key.freeze; freeze_tree(item) }
      when Array then value.each { |item| freeze_tree(item) }
      end
      value.freeze
    end
  end
end
