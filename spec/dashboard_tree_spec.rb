require "feral"
require "feral/dashboard_tree"
require "feral/cmake_inventory"

RSpec.describe Feral::DashboardTree do
  it "expands and collapses individual occurrences and terminates cyclic paths" do
    entry = Feral::CMakeInventory::Entry
    targets = %w[a b].map { |name| entry.new(kind: :library, name: name, arguments: [], source: "CMakeLists.txt") }
    links = [entry.new(kind: :link, name: "a", arguments: %w[PUBLIC b external], source: "CMakeLists.txt"),
             entry.new(kind: :link, name: "b", arguments: %w[PRIVATE a], source: "CMakeLists.txt")]
    inventory = Struct.new(:targets, :links, :dependencies, :entries, :errors).new(targets, links, [], targets + links, [])
    tree = described_class.new(described_class.cmake(inventory))
    tree.expand(tree.visible.first)
    tree.expand(tree.visible.find { |row| row.key == [0, 0] })
    tree.expand(tree.visible.find { |row| row.key == [0, 0, 0] })
    cycle = tree.visible.find { |row| row.node.label == "a [cycle]" }
    expect(cycle).not_to be_nil
    expect(cycle.node.branch?).to be(false)
    expect(tree.expanded?(tree.visible.find { |row| row.key == [0, 1] })).to be(false)
    tree.collapse(tree.visible.find { |row| row.key == [0, 0] })
    expect(tree.visible.map { |row| row.node.label }).not_to include("a [cycle]")
    tree.expand(tree.visible.find { |row| row.key == [0, 0] })
    expect(tree.visible.map { |row| row.node.label }).to include("a [cycle]")
  end
end
