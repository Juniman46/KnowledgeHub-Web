FactoryBot.define do
  factory :user do
    display_name { "テスト花子" }
    sequence(:email) { |number| "user#{number}@example.test" }
    password { "example-passphrase" }
  end
end
