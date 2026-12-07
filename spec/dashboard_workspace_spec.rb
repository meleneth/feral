require "feral"
require "feral/project_dashboard"
require "feral/dashboard_workspace"

RSpec.describe Feral::DashboardWorkspace::Navigation do
  it "cycles focus and maintains independent scrolling" do
    nav = described_class.new
    lengths = [20, 50, 100]
    heights = [5, 5, 5]
    nav.move(8, lengths, heights)
    expect(nav.selection).to eq(8)
    expect(nav.offsets).to eq([4, 0, 0])
    nav.tab
    nav.move(10, lengths, heights)
    nav.tab
    nav.move(12, lengths, heights)
    expect(nav.offsets).to eq([4, 10, 12])
    nav.tab(reverse: true)
    expect(nav.focus).to eq(1)
    nav.tab(reverse: true)
    nav.move(1, lengths, heights)
    expect(nav.offsets).to eq([5, 0, 0])
  end
end
