require "spec_helper"
require "open3"

RSpec.describe "Generator history and documentation" do
  def git(root, *args)
    output, status = Open3.capture2e("git", "-C", root, *args)
    raise output unless status.success?
    output.strip
  end

  it "creates an initial commit for every language" do
    Dir.mktmpdir do |dir|
      Feral::Project::LANGUAGES.each do |language|
        root = Feral::Generator.new.create(language, File.join(dir, language), language: language)
        expect(git(root, "rev-list", "--count", "HEAD")).to eq("1")
        expect(git(root, "status", "--porcelain")).to eq("")
        expect(git(root, "show", "HEAD:README.md")).to include("feral test")
      end
    end
  end

  it "commits each logical operation once with its README and preserves authored content" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile")))
      File.open(File.join(root, "README.md"), "a") { |file| file.puts "My own documentation." }
      git(root, "add", "README.md")
      git(root, "commit", "-m", "Document my project")
      editor.library("simulation")
      expect(git(root, "show", "--pretty=format:", "--name-only", "HEAD").lines.map(&:strip)).to include("README.md", "CMakeLists.txt", "src/simulation/simulation.cpp")
      head = git(root, "rev-parse", "HEAD")
      editor.library("simulation")
      expect(git(root, "rev-parse", "HEAD")).to eq(head)
      editor.ci
      expect(git(root, "log", "-2", "--format=%s").lines.map(&:strip)).to eq(["Add GitLab CI", "Install strict quality policy"])
      expect(File.read(File.join(root, "README.md"))).to include("My own documentation.", "GitLab CI")
      expect(git(root, "status", "--porcelain")).to eq("")
    end
  end

  it "refuses dirty work without staging or modifying it" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      editor = Feral::ProjectEditor.new(Feral::Project.new(File.join(root, "Feralfile")))
      path = File.join(root, "src/main.cpp")
      File.write(path, "user changes")
      expect { editor.library("simulation") }.to raise_error(Feral::Error, /commit or stash/)
      expect(File.read(path)).to eq("user changes")
      expect(git(root, "rev-list", "--count", "HEAD")).to eq("1")
      expect(git(root, "diff", "--cached", "--name-only")).to eq("")
    end
  end
  it "does not commit unrelated changes or erase them during recovery" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      repository = Feral::GitRepository.new(root)
      owned = File.join(root, "owned.txt")
      unrelated = File.join(root, "unrelated.txt")
      changes = {}
      expect do
        repository.transaction("Add owned file", changes: changes) do
          changes[owned] = [nil, "owned"]
          File.write(owned, "owned")
          File.write(unrelated, "user work")
        end
      end.to raise_error(Feral::Error, /unexpected concurrent changes/)
      expect(File.exist?(owned)).to be false
      expect(File.read(unrelated)).to eq("user work")
      expect(git(root, "rev-list", "--count", "HEAD")).to eq("1")
    end
  end
end
