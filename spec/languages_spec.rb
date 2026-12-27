require "spec_helper"

RSpec.describe Feral::Languages do
  it "creates standalone language-native projects and resolves default context" do
    Dir.mktmpdir do |dir|
      {"ruby"=>"Gemfile", "python"=>"pyproject.toml", "vue"=>"package.json"}.each do |language, manifest|
        root = File.join(dir, language)
        expect(Feral::CLI.run(["new", language, "--#{language}"], cwd: dir, env: {})).to eq(0)
        project = Feral::Project.new(File.join(root, "Feralfile"))
        expect(project.language).to eq(language)
        expect(project.active).to eq("default")
        expect(File.file?(File.join(root, manifest))).to be true
        expect(File.exist?(File.join(root, "CMakeLists.txt"))).to be false
        expect { project.activate("android") }.to raise_error(Feral::Error)
        context = Feral::Invocation.new(project: project, configuration: "default", command: "coverage")
        calls = []
        described_class.fetch(language).execute(context, "coverage", runner: ->(*argv) { calls << argv; true })
        expect(calls).not_to be_empty
      end
    end
  end

  it "declares Ruby tooling dependencies in the generated Gemfile" do
    Dir.mktmpdir do |dir|
      described_class.fetch("ruby").scaffold(dir, "example")
      dependencies = GAST.parse_file(File.join(dir, "Gemfile")).gems.to_h { |gem| [gem.name, gem.requirements] }
      expect(dependencies).to eq("rspec" => ["~> 3.13"], "simplecov" => ["~> 0.22"], "rubocop" => ["~> 1.70"])
    end
  end

  it "preserves compatibility with old C++ manifests" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "Feralfile")
      File.write(path, '{"schema":1,"name":"old"}')
      expect(Feral::Project.new(path).language).to eq("cpp")
    end
  end
end
