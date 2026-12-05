require "rails_helper"

RSpec.describe User, type: :model do
  it "有効な属性で保存できる" do
    user = build(:user)

    expect(user.save).to be(true)
    expect(described_class.find(user.id)).to eq(user)
  end

  it "表示名がなければ保存できない" do
    user = build(:user, display_name: nil)

    expect(user.save).to be(false)
    expect(user.errors.of_kind?(:display_name, :blank)).to be(true)
  end

  it "メールアドレスがなければ保存できない" do
    user = build(:user, email: nil)

    expect(user.save).to be(false)
    expect(user.errors.of_kind?(:email, :blank)).to be(true)
  end

  it "パスワードがなければ新規登録できない" do
    user = build(:user, password: nil)

    expect(user.save).to be(false)
    expect(user.errors.of_kind?(:password, :blank)).to be(true)
  end

  it "大文字・小文字と前後の空白だけが異なるメールアドレスでは登録できない" do
    original = create(:user)
    duplicate = build(:user, email: "  #{original.email.upcase}  ")

    expect(duplicate.save).to be(false)
    expect(duplicate.email).to eq(original.email)
    expect(duplicate.errors.of_kind?(:email, :taken)).to be(true)
  end
end
