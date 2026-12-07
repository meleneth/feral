require "feral/dashboard_workspace"
require "feral/dashboard_frame"

RSpec.describe Feral::DashboardFrame do
  it "composes three bounded panes and fixed chrome at supported sizes" do
    [[24, 80], [40, 120], [18, 60]].each do |rows, cols|
      frame = described_class.new(rows, cols)
      nav = Feral::DashboardWorkspace::Navigation.new
      frame.compose(project: "sample", configuration: "desktop", git: "Git: main / clean",
        pages: %w[Home Native Profiles Quality Actions], active_page: 0, visual_title: "Topology",
        lines: frame.prepare([["Targets"], ["Information"], ["child"]]), navigation: nav, notice: nil)
      output = frame.plain.lines.map(&:chomp)
      expect(output.size).to eq(rows)
      expect(output.map(&:length).uniq).to eq([cols])
      expect(frame.plain).to include("Navigator", "Information", "Topology", "Git: main / clean")
      expect(frame.rects.map { |r| r.y + r.h }.max).to eq(rows - 3)
      console = Feral::DashboardConsole.new
      console.toggle
      frame.overlay(console)
      expect(frame.plain).to include("FERAL console", "PgUp/PgDn")
    end
  end
end
