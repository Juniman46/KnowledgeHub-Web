FactoryBot.define do
  # This Hash is a test-only object; no application model or table is required.
  factory :sample_payload, class: Hash do
    label { "FactoryBot動作確認" }
    sequence(:email) { |n| "sample#{n}@example.test" }

    initialize_with { attributes }
    skip_create
  end
end
