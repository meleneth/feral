require "spec_helper"

RSpec.describe Feral::Modules do
  it "exposes every dependency recipe and validates prerequisite references" do
    expect(described_class.all.map(&:name)).to include(*Feral::Recipes::CATALOG.keys)
    described_class.all.each do |entry|
      entry.requires.each { |name| expect(described_class.fetch(name)).to be_a(described_class::Entry) }
      expect(entry.info).to include("Install: feral use #{entry.name}")
    end
    expect(described_class.fetch("sdl_ttf").requires).to eq(["sdl3"])
  end

  it "rejects unsupported target scope before invoking an installer" do
    project = instance_double(Feral::Project, language: "cpp")
    expect { described_class.fetch("coverage").install(Object.new, project, target: "demo") }.to raise_error(Feral::Error, /does not accept/)
    project = instance_double(Feral::Project, language: "ruby")
    expect { described_class.fetch("tracy").install(Object.new, project) }.to raise_error(Feral::Error, /unsupported/)
  end

  it "provides read-only catalog commands outside projects" do
    Dir.mktmpdir do |dir|
      out = StringIO.new
      expect(Feral::CLI.run(%w[modules --cpp], cwd: dir, env: {}, out: out)).to eq(0)
      expect(out.string).to include("tracy", "coverage", "manyfold")
      out = StringIO.new
      expect(Feral::CLI.run(%w[module info sdl_ttf], cwd: dir, env: {}, out: out)).to eq(0)
      expect(out.string).to include("Prerequisites: sdl3")
    end
  end
end
