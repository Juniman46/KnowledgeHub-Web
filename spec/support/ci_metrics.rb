require "json"
require "rspec/core/formatters"

module CiMetrics
  def self.write(filename)
    path = File.join(ENV.fetch("CI_RSPEC_RESULTS_DIR"), filename)
    File.write(path, JSON.generate(yield))
  rescue StandardError
    warn "Could not record CI metrics for #{filename}."
  end

  class CoverageFormatter
    def format(result)
      CiMetrics.write("coverage.json") do
        { line: result.covered_percent(:line), branch: result.covered_percent(:branch) }
      end
    end
  end

  class RSpecFormatter
    RSpec::Core::Formatters.register self, :dump_summary

    def initialize(_output); end

    def dump_summary(summary)
      CiMetrics.write("rspec.json") do
        { examples: summary.example_count, failures: summary.failure_count,
          outside_errors: summary.errors_outside_of_examples_count }
      end
    end
  end
end
