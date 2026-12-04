ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
abort("Run the test suite in the test environment") unless Rails.env.test?
require "rspec/rails"
