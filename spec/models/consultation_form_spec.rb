require "rails_helper"

RSpec.describe ConsultationForm do
  let(:team) { Team.create!(name: "スタジオ") }
  let(:member) { join(team) }
  let(:category) { Category.find_or_create_by!(team_id: nil, name: "設備・備品") }
  let(:source) { consultation(body: "受付で点検票を確認しました。").save!(member) }
  let(:form) { consultation(quoted_record_id: source.id.to_s, consultation_supplement: "今回は戻す時だけです。") }

  it "表題を補い、署名に含めた引用元と補足を本文とは別に一度だけ保存する" do
    expect(form).to be_valid
    expect(form.title).to eq("スプリングの異音")
    expect(form.attributes_for_confirmation).to include("quoted_record_id" => source.id.to_s,
                                                        "consultation_supplement" => form.consultation_supplement)
    saved = form.save!(member)
    expect { expect(form.save!(member)).to eq(saved) }.not_to change(Record, :count)
    expect(saved.quoted_record).to eq(source)
    expect(saved.consultation_supplement).to eq(form.consultation_supplement)
    expect(saved.original_entry.displayed_version.body).to eq(form.body)
  end

  it "手入力の表題を優先し、引用を外したときは補足も記録しない" do
    saved = consultation(title: "そのままの表題", quoted_record_id: "", consultation_supplement: "").save!(member)
    expect(saved).to have_attributes(title: "そのままの表題", quoted_record_id: nil, consultation_supplement: nil)
    expect(consultation(consultation_supplement: "補足のみ")).not_to be_valid
  end

  it "別チーム・共有・不正なID・自身の投稿を引用できない" do
    other = consultation.save!(join(Team.create!(name: "別スタジオ")))
    share = DirectShareForm.new(category_id: category.id, title: "共有", body: "お知らせ",
                                submission_key: SecureRandom.uuid).save!(member)
    [ other.id, share.id, "#{source.id}abc" ].each do |id|
      expect(consultation(quoted_record_id: id)).not_to be_valid
    end
    expect(consultation(submission_key: source.submission_key, quoted_record_id: source.id)).not_to be_valid
  end

  it "確認後に引用元が取り下げられた場合、保存時にも再確認する" do
    expect(form).to be_valid
    withdraw(source)
    expect { form.save!(member) }.to raise_error(ActiveModel::ValidationError)
    expect(Record.find_by(submission_key: form.submission_key)).to be_nil
  end

  it "引用元を取り下げると引用先から読めず、引用先も取り下げると補足を消去する" do
    saved = form.save!(member)
    expect(saved.quoted_record).to eq(source)
    withdraw(source)
    expect(saved.quoted_record).to be_nil
    withdraw(saved)
    expect(saved.reload).to have_attributes(quoted_record_id: nil, consultation_supplement: nil)
  end

  it "投稿せず解決した下書きは再送で公開できず、元の相談の取り下げで削除する" do
    source.update!(status: "completed")
    draft = { "category_id" => category.id, "body" => form.body }
    item = ConsultationResolution.resolve!(member, source.id, form.submission_key, draft)
    expect { form.save!(member) }.to raise_error(ActiveRecord::RecordNotFound)
    expect(Record.find_by(submission_key: form.submission_key)).to be_nil
    withdraw(source)
    expect(ConsultationResolution.exists?(item.id)).to be(false)
  end

  def join(studio)
    studio.memberships.create!(user: create(:user), role: "member", joined_at: 1.day.ago)
  end

  def consultation(**overrides)
    fields = { team_id: team.id, category_id: category.id, body: "スプリングの異音。確認をお願いします。",
               submission_key: SecureRandom.uuid }
    described_class.new(fields.merge(overrides))
  end

  def withdraw(record)
    record.withdraw_consultation!(member, confirmation: record.withdrawal_confirmation(member))
  end
end
