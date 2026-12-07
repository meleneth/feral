require "feral/dashboard_tree"

RSpec.describe Feral::DashboardTree do
  it "follows evaluated IDs and terminates cycles, even with duplicate names" do
    target = Struct.new(:id, :name, :type, :dependency_ids, :sources, :artifacts)
    a = target.new("a::1", "game", "EXECUTABLE", ["b::2"], ["main.cpp"], ["game"])
    b = target.new("b::2", "game", "STATIC_LIBRARY", ["a::1", "missing"], [], [])
    config = Struct.new(:name, :targets).new("Debug", [a, b])
    tree = described_class.new([described_class.evaluated(config)])
    [[0], [0,0], [0,0,0], [0,0,0,0], [0,0,0,0,0]].each do |key|
      tree.expand(tree.visible.find { |row| row.key == key })
    end
    expect(tree.visible.map { |row| row.node.label }).to include("game [cycle]", "missing")
    tree.replace_root(0, described_class.evaluated(config))
    expect(tree.visible.size).to eq(1)
  end
end
