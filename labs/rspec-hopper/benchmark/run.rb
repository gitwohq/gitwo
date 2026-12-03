# frozen_string_literal: true

require "json"
require "securerandom"
require "tmpdir"
require "rbconfig"
require "etc"

CLOCK = Process::CLOCK_MONOTONIC
CASES = [0, 1, 2, 4, 8].freeze
REPEATS = Integer(ENV.fetch("BENCHMARK_REPEATS", "3"))
abort "BENCHMARK_REPEATS must be between 1 and 10" unless (1..10).cover?(REPEATS)
ENV.fetch("HOPPER_REDIS_URL")
WORKLOAD = ENV.fetch("BENCHMARK_WORKLOAD", "wait")
abort "Unsupported workload" unless %w[wait cpu].include?(WORKLOAD)
ENV["BENCHMARK_WORKLOAD"] = WORKLOAD

def measure(*argv, env: {})
  start = Process.clock_gettime(CLOCK)
  abort "Command failed: #{argv.join(' ')}" unless system(env, *argv)
  Process.clock_gettime(CLOCK) - start
end

def median(values)
  sorted = values.sort
  middle = sorted.length / 2
  sorted.length.odd? ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2.0
end

def sample(workers, dir)
  if workers.zero?
    output = File.join(dir, "rspec.json")
    elapsed = measure("bundle", "exec", "rspec", "--seed", "1234", "--format", "json", "--out", output, "benchmark")
    summary = JSON.parse(File.read(output)).fetch("summary")
    abort "Invalid baseline" unless summary.fetch("example_count") == 64 && summary.fetch("failure_count").zero? && summary.fetch("pending_count").zero?
    return { workers: workers, execution_seconds: elapsed, report_seconds: nil, total_seconds: elapsed }
  end

  env = { "HOPPER_BUILD_ID" => SecureRandom.uuid, "HOPPER_WORKER_ID" => "benchmark" }
  output = File.join(dir, "hopper.json")
  execution = measure("bundle", "exec", "rspec-hopper", "work", "--unit", "example", "--processes", workers.to_s, "--seed", "1234", "--", "benchmark", env: env)
  report = measure("bundle", "exec", "rspec-hopper", "report", "--min-examples", "64", "--timeout", "30", "--summary-out", output, env: env)
  summary = JSON.parse(File.read(output))
  abort "Invalid Hopper sample" unless summary.fetch("verdict") == "passed" && summary.fetch("total_examples") == 64 && summary.fetch("finalized_count") == 64 && summary.fetch("failed").empty? && summary.fetch("reclaim_counts").empty? && summary.fetch("retry_counts").empty?
  { workers: workers, execution_seconds: execution, report_seconds: report, total_seconds: execution + report }
end

samples = []
Dir.mktmpdir("gitwo-hopper-benchmark") do |dir|
  # Warm every configuration once. Warmups are excluded from measurements.
  CASES.each { |workers| sample(workers, dir) }
  REPEATS.times do |round|
    # Rotate execution order to reduce systematic ordering bias.
    CASES.rotate(round).each do |workers|
      samples << sample(workers, dir).merge(round: round + 1)
    end
  end
end

baseline = median(samples.select { |s| s[:workers].zero? }.map { |s| s[:total_seconds] })
results = CASES.map do |workers|
  group = samples.select { |s| s[:workers] == workers }
  total = median(group.map { |s| s[:total_seconds] })
  {
    mode: workers.zero? ? "plain_rspec" : "hopper",
    workers: workers.zero? ? 1 : workers,
    median_execution_seconds: median(group.map { |s| s[:execution_seconds] }),
    median_report_seconds: workers.zero? ? nil : median(group.map { |s| s[:report_seconds] }),
    median_total_seconds: total,
    min_total_seconds: group.map { |s| s[:total_seconds] }.min,
    max_total_seconds: group.map { |s| s[:total_seconds] }.max,
    speedup_vs_plain_rspec: baseline / total
  }
end
result = {
  workload: "64 synthetic #{WORKLOAD}-bound examples",
  repetitions: REPEATS,
  ruby: RUBY_DESCRIPTION,
  platform: RUBY_PLATFORM,
  cpu_count: Etc.nprocessors,
  runner_os: ENV["RUNNER_OS"],
  runner_arch: ENV["RUNNER_ARCH"],
  samples: samples,
  results: results
}
File.write("benchmark-results-#{WORKLOAD}.json", JSON.pretty_generate(result) + "\n")
puts JSON.pretty_generate(result)
