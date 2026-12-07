require "feral"
require "feral/dashboard_workspace"

RSpec.describe Feral::DashboardPages do
  it "keeps screen state independent and maps the evaluated root locally" do
    node = Feral::DashboardTree::Node
    roots = %w[Overview Targets].map { |label| node.new(label: label) }
    roots << node.new(label: "Evaluated targets")
    roots << node.new(label: "Build profiles (1)", children: [])
    roots << node.new(label: "Capabilities (0)")
    roots << node.new(label: "Quit")
    pages = described_class.partition(roots, evaluation_index: 2, navigation: Feral::DashboardWorkspace::Navigation)
    expect(pages.map(&:title)).to eq(%w[Home Native Profiles Quality Actions])
    expect(pages[1].evaluation_index).to eq(1)
    pages[1].navigation.move(1, [2, 0, 0], [5, 5, 5])
    expect(pages[0].navigation.selection).to eq(0)
    expect(pages[1].navigation.selection).to eq(1)
  end
end
