# frozen_string_literal: true

RSpec.describe "Recovery control" do
  it "finalizes a unit after a worker is lost or a transient failure" do
    worker = ENV.fetch("HOPPER_WORKER_ID")
    case ENV.fetch("RECOVERY_MODE")
    when "crash"
      if worker == "victim"
        File.write(ENV.fetch("RECOVERY_MARKER"), "reserved")
        sleep 60
        raise "Victim was not terminated"
      end
    when "flaky"
      marker = ENV.fetch("RECOVERY_MARKER")
      unless File.exist?(marker)
        File.write(marker, "first attempt failed")
        raise "Synthetic transient failure on first attempt"
      end
    else
      raise "Unknown recovery mode"
    end
    expect(worker).to eq("survivor")
  end
end
