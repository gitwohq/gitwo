# frozen_string_literal: true

mode = ENV.fetch("BENCHMARK_WORKLOAD", "wait")
raise "Unsupported benchmark workload: #{mode}" unless %w[wait cpu].include?(mode)

RSpec.describe "Synthetic #{mode}-bound benchmark" do
  64.times do |index|
    it "completes workload #{index + 1}" do
      if mode == "wait"
        sleep([0.01, 0.03, 0.08, 0.28][index % 4])
        expect(index).to be < 64
      else
        iterations = [100_000, 300_000, 800_000, 2_800_000][index % 4]
        accumulator = 0
        iterations.times { |i| accumulator += i & 1 }
        expect(accumulator).to eq(iterations / 2)
      end
    end
  end
end
