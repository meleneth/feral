require "feral/dashboard_tree"
require "feral/dashboard_visuals"

RSpec.describe Feral::DashboardVisuals do
  it "shows incoming and outgoing relationships separately at narrow widths" do
    node = Feral::DashboardTree::Node.new(label: "selected", topology: {
      kind: "Evaluated build dependencies", incoming: ["app"], outgoing: ["library"]})
    lines = described_class.topology(node, 28)
    expect(lines).to include("Used by (1)", "  app", "Depends on (1)", "  library")
    expect(lines.find { |line| line.start_with?("│") }).to include("selected")
  end

  it "scales capability bars to the total" do
    lines = described_class.distribution([["installed", 3], ["available", 1]], [], 40)
    expect(lines.grep(/installed/).first.count("█")).to eq(15)
    expect(lines.grep(/available/).first.count("█")).to eq(5)
  end
end
