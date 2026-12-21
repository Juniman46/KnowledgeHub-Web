require "json"

def read_metrics(directory, filename)
  return {} unless directory

  data = JSON.parse(File.read(File.join(directory, filename)))
  data.is_a?(Hash) ? data : {}
rescue JSON::ParserError, SystemCallError
  {}
end

def count(value)
  value.is_a?(Integer) && value >= 0 ? value : "取得失敗"
end

def percentage(value)
  value.is_a?(Numeric) && value.between?(0, 100) ? format("%.2f%%", value) : "取得失敗"
end

results_dir = ENV.fetch("CI_RSPEC_RESULTS_DIR", nil)
rspec = read_metrics(results_dir, "rspec.json")
coverage = read_metrics(results_dir, "coverage.json")

rows = [
  [ "RSpec 実行件数", count(rspec["examples"]) ],
  [ "RSpec 失敗件数", count(rspec["failures"]) ],
  [ "行カバレッジ", percentage(coverage["line"]) ],
  [ "分岐カバレッジ", percentage(coverage["branch"]) ]
]
outside_errors = rspec["outside_errors"]
rows << [ "テスト例の実行外で発生したエラー件数", outside_errors ] if outside_errors.is_a?(Integer) && outside_errors.positive?

File.open(ENV.fetch("GITHUB_STEP_SUMMARY"), "a") do |summary|
  summary.puts "## RSpecとカバレッジ", "", "| 指標 | 結果 |", "| --- | --- |"
  rows.each { |name, value| summary.puts "| #{name} | #{value} |" }
end
