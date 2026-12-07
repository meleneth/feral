require "feral/dashboard_theme"
require "stringio"

RSpec.describe Feral::DashboardTheme do
  it "uses exact Lospec500 colors for every semantic role" do
    expect(described_class::PALETTE.size).to eq(42)
    expect(described_class::PALETTE.uniq.size).to eq(42)
    expect(described_class.rgb(:background)).to eq([16, 18, 28])
    expect(described_class.rgb(:focus)).to eq([243, 168, 51])
    expect(described_class.rgb(:text)).to eq([246, 232, 224])
    described_class::ROLES.each_key do |role|
      expect(described_class::PALETTE).to include(described_class.rgb(role).map { |v| "%02x" % v }.join)
    end
  end

  it "sets both foreground and background explicitly" do
    expect(described_class.pen).to eq("\e[38;2;246;232;224;48;2;16;18;28m")
  end

  it "preserves plain output without a terminal or with NO_COLOR" do
    expect(described_class.paint("test", out: StringIO.new)).to eq("test")
    tty = double(tty?: true)
    expect(described_class.enabled?(tty, env: {"NO_COLOR"=>""})).to be(false)
  end

  it "keeps color escape construction out of dashboard renderers" do
    %w[project_dashboard dashboard_workspace dashboard_pages].each do |name|
      source = File.read(File.expand_path("../lib/feral/#{name}.rb", __dir__))
      expect(source).not_to match(/\\e\[(?:38;2|48;2|7m)/)
      expect(source).not_to match(/\b[0-9a-f]{6}\b/i)
    end
  end
end
