require "simplecov"

ci_results_dir = ENV.fetch("CI_RSPEC_RESULTS_DIR", nil)
require_relative "support/ci_metrics" if ci_results_dir

# Start coverage before Rails or any application code is loaded.
SimpleCov.start "rails" do
  enable_coverage :branch
  if ci_results_dir
    coverage_path File.join(ci_results_dir, "coverage")
    formatter CiMetrics::CoverageFormatter
  end
end
