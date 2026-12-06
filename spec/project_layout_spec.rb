require "feral"
require "feral/project_dashboard"
require "tmpdir"
require "stringio"

RSpec.describe Feral::Project do
  def with_manifest(data)
    Dir.mktmpdir do |root|
      path = File.join(root, "Feralfile")
      File.write(path, JSON.generate(data))
      yield described_class.new(path)
    end
  end

  Feral::Project::LANGUAGES.each do |language|
    it "loads legacy and explicit layouts for #{language}" do
      legacy = {"schema"=>1, "name"=>"sample", "language"=>language}
      explicit = Feral::ProjectLayout.manifest("sample", language)
      with_manifest(legacy) do |project|
        expect(project.build_layout).to eq(explicit.fetch("build"))
        expect(project.dependency_layout).to eq(explicit.fetch("dependencies"))
      end
      with_manifest(explicit) do |project|
        expect(project.metadata.fetch("schema")).to eq(2)
        expect(project.build_layout).to be_frozen
        expect(project.active).to eq(explicit.fetch("default_configuration"))
        expect(Feral::DashboardScreens.fetch(language)).to be < Feral::DashboardScreens::Base
      end
    end
  end

  it "validates local activation against project configuration declarations" do
    data = Feral::ProjectLayout.manifest("sample", "cpp").merge(
      "configurations"=>%w[desktop release], "default_configuration"=>"desktop")
    with_manifest(data) do |project|
      expect(project.active).to eq("desktop")
      project.activate("release")
      expect(project.active).to eq("release")
      expect { project.activate("debug") }.to raise_error(Feral::Error)
    end
  end

  it "rejects layouts the adapter cannot honor" do
    data = Feral::ProjectLayout.manifest("sample", "cpp")
    data.fetch("build")["root"] = "custom"
    expect { with_manifest(data) {} }.to raise_error(Feral::Error, /unsupported build layout/)
  end
end
