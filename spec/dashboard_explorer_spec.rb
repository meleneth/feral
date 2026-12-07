require "feral/dashboard_workspace"

RSpec.describe "dashboard explorer" do
  it "offers reverse edges for evaluated targets using IDs" do
    target = Struct.new(:id, :name, :type, :dependency_ids, :sources, :artifacts)
    a = target.new("a", "app", "EXECUTABLE", ["b"], [], [])
    b = target.new("b", "lib", "STATIC_LIBRARY", [], [], [])
    config = Struct.new(:name, :targets).new("Debug", [a, b])
    root = Feral::DashboardTree.evaluated(config)
    lib = root.children.find { |node| node.label == "lib" }
    used_by = lib.children.find { |node| node.label == "Used by (1)" }
    expect(used_by.children.first.label).to eq("app")
    expect(used_by.children.first.children.first.children.first.label).to eq("lib [cycle]")
  end

  it "makes home destinations actionable" do
    node = Feral::DashboardTree::Node
    roots = [node.new(label: "Overview"), node.new(label: "Targets")]
    visited = []
    pages = Feral::DashboardPages.partition(roots, evaluation_index: nil,
      navigation: Feral::DashboardWorkspace::Navigation, navigate: ->(index) { visited << index })
    pages.first.tree.roots.find { |entry| entry.label == "Native explorer" }.action.call
    expect(visited).to eq([1])
  end
end
