require "rails_helper"

RSpec.describe PersonalInvitationNotifier, type: :job do
  include ActiveJob::TestHelper

  let(:team) { Team.create!(name: "北浜スタジオ") }
  let(:owner) { create(:user, display_name: "ユウキ", email_verified_at: Time.current) }
  let(:guest) { create(:user, display_name: "ミナ", email_verified_at: Time.current) }
  let(:issuer) { Membership.create!(team:, user: owner, role: "representative", joined_at: Time.current) }
  let(:code) { InvitationCode.issue!(guest) }
  let(:invitation) { PersonalInvitation.issue!(issuer, code) }

  before { ActionMailer::Base.deliveries.clear }
  after { ActionMailer::Base.deliveries.clear }

  it "招待された本人だけに、リンクや招待用IDのないお知らせを送る" do
    perform_enqueued_jobs { expect(described_class.deliver(invitation)).to be(true) }
    message = ActionMailer::Base.deliveries.sole
    expect(message.to).to eq([ guest.email ])
    expect(message.body.decoded).to include(team.name, owner.display_name, "このチームに参加する")
    expect(message.body.decoded).not_to include(code.value, "https://", "http://", guest.email, owner.email)
    expect(guest.active_teams).to be_empty
  end

  it "外部リンクや改行を含む表示名をメールに差し込まない" do
    owner.update!(display_name: "ユウキ\nhttps://invalid.example/")
    team.update!(name: "www.invalid.example")
    described_class.perform_now(invitation.id)
    message = ActionMailer::Base.deliveries.sole
    expect(message.subject).not_to include("invalid.example")
    expect(message.body.decoded).not_to include("invalid.example", "ユウキ")
  end

  it "配信直前までに取り消された招待を通知しない" do
    invitation.revoke!(issuer)
    expect { described_class.perform_now(invitation.id) }.not_to change(ActionMailer::Base.deliveries, :size)
  end

  it "宛先が未確認になった利用者には通知しない" do
    id = invitation.id
    guest.update!(email_verified_at: nil)
    expect { described_class.perform_now(id) }.not_to change(ActionMailer::Base.deliveries, :size)
  end

  it "メール配信が無効なときは通知を予約しない" do
    allow(AccountMailer).to receive(:perform_deliveries).and_return(false)
    expect(described_class).not_to receive(:perform_later)
    expect(described_class.deliver(invitation)).to be(false)
  end

  it "配信予約が失敗しても招待を維持し、例外本文をログに残さない" do
    allow(described_class).to receive(:perform_later).and_raise(StandardError, guest.email)
    expect(Rails.logger).to receive(:warn).with("Personal invitation notice could not be queued (StandardError)")
    expect(described_class.deliver(invitation)).to be(false)
    expect(PersonalInvitation.available).to include(invitation)
  end

  it "配信エラーでも招待を維持し、例外本文をログに残さない" do
    allow(AccountMailer).to receive(:personal_invitation).and_raise(StandardError, guest.email)
    expect(Rails.logger).to receive(:warn).with("Personal invitation notice could not be delivered (StandardError)")
    described_class.perform_now(invitation.id)
    expect(PersonalInvitation.available).to include(invitation)
  end
end
