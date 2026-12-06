require "spec_helper"
require "open3"

RSpec.describe "External tool history" do
  def history(root)
    output, status = Open3.capture2e("git", "-C", root, "log", "--format=%s")
    raise output unless status.success?
    output.lines.map(&:strip)
  end

  it "commits lockfile resolution independently and skips repeated identical output" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"), language: "ruby")
      context = Feral::Invocation.new(project: Feral::Project.new(File.join(root, "Feralfile")), configuration: "default", command: "configure")
      2.times do
        Feral::Languages::Mutations.execute(context, "configure") do
          File.write(File.join(root, "Gemfile.lock"), "locked\n")
        end
      end
      expect(history(root)).to eq(["Resolve ruby dependencies", "Bootstrap ruby project demo"])
    end
  end

  it "commits only formatting and rolls back allowed writes after failure" do
    Dir.mktmpdir do |dir|
      root = Feral::Generator.new.create("demo", File.join(dir, "demo"))
      context = Feral::Invocation.new(project: Feral::Project.new(File.join(root, "Feralfile")), configuration: "debug", command: "format")
      path = File.join(root, "src/main.cpp")
      Feral::Languages::Mutations.execute(context, "format") { File.write(path, "int main() {}\n") }
      expect(history(root).first).to eq("Format cpp source")
      expect do
        Feral::Languages::Mutations.execute(context, "format") do
          File.write(path, "broken")
          raise Feral::Error, "formatter failed"
        end
      end.to raise_error(Feral::Error, /formatter failed/)
      expect(File.read(path)).to eq("int main() {}\n")
      expect(history(root).length).to eq(2)
    end
  end
end
