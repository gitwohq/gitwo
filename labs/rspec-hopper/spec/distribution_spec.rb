# frozen_string_literal: true

RSpec.describe "Synthetic distributed workload" do
  16.times do |index|
    it "completes unit #{index + 1}" do
      sleep(0.15 + (index % 4) * 0.15)
      puts "unit=#{index + 1} worker=#{ENV.fetch("HOPPER_WORKER_ID", "native")} pid=#{Process.pid}"
      expect(index == 7 && ENV["INJECT_FAILURE"] == "true").to be(false)
    end
  end
end
