# frozen_string_literal: true

require "json"
require "securerandom"
require "tmpdir"
require "etc"

REPEATS = Integer(ENV.fetch("BENCHMARK_REPEATS", "3"))
abort "Expected 1-10 repetitions" unless (1..10).cover?(REPEATS)
ENV.fetch("HOPPER_REDIS_URL")
CASES = [["plain", 1]] + [2, 4, 8].flat_map { |n| %w[parallel_filesize hopper_file hopper_example].map { |mode| [mode, n] } }

def measure(*args, env: {})
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  abort "Failed: #{args.join(' ')}" unless system(env, *args)
  Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
end

def validate_rspec(paths, workers)
  abort "Expected #{workers} reports, got #{paths.size}" unless paths.size == workers
  examples = paths.flat_map do |path|
    report = JSON.parse(File.read(path))
    summary = report.fetch("summary")
    abort "RSpec failure or pending example" unless summary.fetch("failure_count").zero? && summary.fetch("pending_count").zero?
    report.fetch("examples")
  end
  abort "Expected 64 unique passing examples" unless examples.size == 64 && examples.map { |ex| ex.fetch("id") }.uniq.size == 64 && examples.all? { |ex| ex.fetch("status") == "passed" }
end

def sample(mode, workers, specs, out)
  Dir.mktmpdir("sample-", out) do |dir|
    if mode == "plain"
      report = File.join(dir, "plain.json")
      execution = measure("bundle", "exec", "rspec", "--seed", "1234", "--format", "json", "--out", report, specs)
      validate_rspec([report], 1)
      reporting = 0.0
    elsif mode == "parallel_filesize"
      # parallel_tests replaces this literal with the individual process number.
      pattern = File.join(dir, 'worker-$TEST_ENV_NUMBER.json')
      execution = measure("bundle", "exec", "parallel_rspec", "-n", workers.to_s, "--group-by", "filesize", "--test-options", "--seed 1234 --format json --out #{pattern}", specs)
      validate_rspec(Dir.glob(File.join(dir, "worker-*.json")), workers)
      reporting = 0.0
    else
      unit = mode.delete_prefix("hopper_")
      env = { "HOPPER_BUILD_ID" => SecureRandom.uuid, "HOPPER_WORKER_ID" => "comparison" }
      execution = measure("bundle", "exec", "rspec-hopper", "work", "--unit", unit, "--processes", workers.to_s, "--seed", "1234", "--", specs, env: env)
      path = File.join(dir, "report.json")
      reporting = measure("bundle", "exec", "rspec-hopper", "report", "--min-examples", "64", "--timeout", "30", "--summary-out", path, env: env)
      summary = JSON.parse(File.read(path))
      expected_units = unit == "file" ? 16 : 64
      abort "Invalid Hopper result" unless summary.fetch("verdict") == "passed" && summary.fetch("total_examples") == 64 && summary.fetch("finalized_count") == expected_units && summary.fetch("failed").empty? && summary.fetch("retry_counts").empty? && summary.fetch("reclaim_counts").empty?
    end
    { mode: mode, workers: workers, execution_seconds: execution, report_seconds: reporting, total_seconds: execution + reporting }
  end
end

def median(values)
  sorted = values.sort
  n = sorted.size
  n.odd? ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2.0
end

samples = []
Dir.mktmpdir("gitwo-comparison-") do |root|
  # Equal-sized files with unequal durations; 64 examples, 6.4 seconds nominal wait.
  specs = File.join(root, "spec")
  Dir.mkdir(specs)
  16.times do |i|
    wait_ms = [10, 30, 80, 280][i % 4]
    File.write(File.join(specs, format("group_%02d_spec.rb", i)), <<~RUBY)
      RSpec.describe "Workload #{format('%02d', i)}" do
        4.times do |n|
          it("completes example " + n.to_s) do
            sleep(#{format('%03d', wait_ms).to_i}.fdiv(1000))
            expect(n).to be < 4
          end
        end
      end
    RUBY
  end
  # Pad source sizes so the filesize strategy cannot infer duration from text length.
  paths = Dir.glob(File.join(specs, "*_spec.rb"))
  max_size = paths.map { |p| File.size(p) }.max
  paths.each { |p| File.open(p, "a") { |f| f.write(" " * (max_size - File.size(p))) } }

  CASES.each { |mode, n| sample(mode, n, specs, root) }
  REPEATS.times do |round|
    CASES.rotate(round).each do |mode, n|
      samples << sample(mode, n, specs, root).merge(round: round + 1)
    end
  end
end

baseline = median(samples.select { |s| s[:mode] == "plain" }.map { |s| s[:total_seconds] })
results = CASES.map do |mode, workers|
  group = samples.select { |s| s[:mode] == mode && s[:workers] == workers }
  total = median(group.map { |s| s[:total_seconds] })
  { mode: mode, workers: workers, median_total_seconds: total, min_total_seconds: group.map { |s| s[:total_seconds] }.min, max_total_seconds: group.map { |s| s[:total_seconds] }.max, speedup_vs_plain: baseline / total }
end
data = { workload: "64 wait-bound examples across 16 equal-size files with skewed durations", repetitions: REPEATS, ruby: RUBY_DESCRIPTION, cpu_count: Etc.nprocessors, samples: samples, results: results }
File.write("comparison-results.json", JSON.pretty_generate(data) + "\n")
puts JSON.pretty_generate(data)
