require "feral/dashboard_job"
require "rbconfig"
require "timeout"

RSpec.describe Feral::DashboardJob do
  it "drains output incrementally and reports exit status" do
    job = described_class.new
    lines = []
    begin
      job.start([RbConfig.ruby, "-e", '$stdout.sync=true; puts "first"; sleep 0.2; puts "second"'], cwd: Dir.pwd)
      Timeout.timeout(5) do
        while job.running?
          IO.select([job.reader].compact, nil, nil, 0.02)
          job.poll { |line| lines << line.chomp }
        end
      end
      expect(lines).to eq(["first", "second", "Exit: 0"])
      expect(job.success?).to be(true)
    ensure
      job.close
    end
  end
end
