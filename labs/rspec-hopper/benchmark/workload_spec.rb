# frozen_string_literal: true

RSpec.describe "Synthetic wait-bound benchmark" do
  64.times do |index|
    it "completes workload #{index + 1}" do
      sleep([0.01, 0.03, 0.08, 0.28][index % 4])
      expect(index).to be < 64
    end
  end
end
