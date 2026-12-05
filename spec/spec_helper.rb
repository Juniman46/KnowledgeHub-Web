require "simplecov"

# Start coverage before Rails or any application code is loaded.
SimpleCov.start "rails" do
  enable_coverage :branch
end
