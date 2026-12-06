Category.insert_all([ { name: "設備・備品" }, { name: "お客様対応" } ], unique_by: :name)

load Rails.root.join("db/seeds/issue_10_demo.rb") if Rails.env.development? && ENV["ISSUE_10_DEMO"] == "1"
