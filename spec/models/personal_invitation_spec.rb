require "rails_helper"

RSpec.describe PersonalInvitation, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:team) { Team.create!(name: "北浜スタジオ") }
  let(:other_team) { Team.create!(name: "梅田スタジオ") }
  let(:issuer) { representative(team) }
  let(:recipient) { verified_user }
  let(:code) { InvitationCode.issue!(recipient) }
  let(:invitation) { described_class.issue!(issuer, code) }

  it "確認では消費せず、送信時に本人のIDとQRの両方を消費し、まだ所属を作らない" do
    qr = InvitationCode.issue!(recipient, kind: "qr")
    expect(InvitationCode.preview(code.value, issuer)).to eq(code)
    expect(InvitationCode.preview(qr.value, issuer)).to eq(qr)
    expect(invitation).to have_attributes(team:, issuer:, recipient:)
    expect(recipient.memberships).to be_empty
    expect(InvitationCode.locate(code.value)).to be_nil
    expect(InvitationCode.locate(qr.value)).to be_nil
    expect(described_class.issue!(representative(other_team), qr)).to be_nil
    expect(described_class.available.sole).to eq(invitation)
  end

  it "QRから送信した場合も別の代表者による二重送信を拒否する" do
    qr = InvitationCode.issue!(recipient, kind: "qr")
    expect(described_class.issue!(issuer, qr)).to be_present
    fresh = InvitationCode.issue!(recipient)
    expect(InvitationCode.preview(fresh.value, issuer)).to be_nil
    expect(described_class.issue!(representative(team), fresh)).to be_nil
    expect(InvitationCode.locate(fresh.value)).to eq(fresh)
  end

  it "自分と所属済みの仲間を除外し、別チームの利用者は招待できる" do
    own = InvitationCode.issue!(issuer.user)
    expect(InvitationCode.preview(own.value, issuer)).to be_nil
    expect(described_class.issue!(issuer, own)).to be_nil
    member = representative(team)
    existing = InvitationCode.issue!(member.user)
    expect(described_class.issue!(issuer, existing)).to be_nil
    expect(described_class.issue!(representative(other_team), existing)).to be_present
  end

  it "代表者が招待の送信前に権限を失った場合はコードを消費しない" do
    expect(InvitationCode.preview(code.value, issuer)).to eq(code)
    Membership.where(id: issuer.id).update_all(role: "member")
    expect(described_class.issue!(issuer, code)).to be_nil
    expect(InvitationCode.preview(code.value, issuer)).to be_nil
    expect(InvitationCode.locate(code.value)).to eq(code)
  end

  it "再発行や期限切れの前に開いた古い確認画面から送信できない" do
    expect(InvitationCode.preview(code.value, issuer)).to eq(code)
    replacement = InvitationCode.issue!(recipient, regenerate: true)
    expect(described_class.issue!(issuer, code)).to be_nil
    travel_to(replacement.expires_at, with_usec: true) { expect(described_class.issue!(issuer, replacement)).to be_nil }
  end

  it "宛先の本人だけが一度だけ承諾でき、一般メンバーとして参加する" do
    stranger = verified_user
    expect(invitation.accept!(stranger)).to eq(:unavailable)
    expect(invitation.decline!(stranger)).to be(false)
    stale = described_class.find(invitation.id)
    expect(invitation.accept!(recipient)).to eq(:joined)
    expect(recipient.memberships.active.sole).to have_attributes(team:, role: "member", welcome_seen_at: nil)
    expect(invitation.reload.accepted_at).to be_present
    expect(stale.accept!(recipient)).to eq(:unavailable)
    expect(stale.revoke!(issuer)).to be(false)
    expect(stale.decline!(recipient)).to be(false)
  end

  it "同一チームの代表者だけが取り消せ、古い参加画面では承諾できない" do
    stale = described_class.find(invitation.id)
    expect(invitation.revoke!(representative(other_team))).to be(false)
    expect(invitation.revoke!(representative(team))).to be(true)
    expect(stale.accept!(recipient)).to eq(:unavailable)
    expect(stale.decline!(recipient)).to be(false)
    expect(recipient.memberships).to be_empty
  end

  it "見送り後は同じコードを再使用できず、新しいIDで招待し直せる" do
    expect(invitation.decline!(recipient)).to be(true)
    expect(invitation.accept!(recipient)).to eq(:unavailable)
    expect(described_class.issue!(issuer, code)).to be_nil
    expect(described_class.issue!(issuer, InvitationCode.issue!(recipient))).to be_present
  end

  it "7日後の期限ちょうどに失効し、新しい招待に置き換えられる" do
    freeze_time do
      expect(invitation.expires_at).to eq(7.days.from_now)
      travel_to(invitation.expires_at)
      expect(invitation.accept!(recipient)).to eq(:unavailable)
      renewed = described_class.issue!(issuer, InvitationCode.issue!(recipient))
      expect(described_class.available.sole).to eq(renewed)
      expect(invitation.reload.revoked_at).to be_present
    end
  end

  it "代表者が脱退した後は届いた招待を表示せず、承諾できない" do
    expect(described_class.available.find_by(id: invitation.id)).to eq(invitation)
    issuer.update!(left_at: Time.current)
    expect(described_class.available).to be_empty
    expect(invitation.accept!(recipient)).to eq(:unavailable)
  end

  it "受取人がメール未確認になった場合は招待を表示せず、承諾できない" do
    expect(invitation).to be_present
    User.where(id: recipient.id).update_all(email_verified_at: nil)
    expect(described_class.available).to be_empty
    expect(invitation.accept!(recipient)).to eq(:unavailable)
  end

  it "従来のリンクで参加した場合は、退会しても失効した個人宛て招待は復活しない" do
    expect(invitation).to be_present
    legacy, = TeamInvitation.issue!(issuer)
    expect(legacy.accept!(recipient)).to eq(:joined)
    expect(described_class.available).to be_empty
    recipient.memberships.active.sole.update!(left_at: Time.current)
    expect(invitation.accept!(recipient)).to eq(:unavailable)
  end

  it "参加の確定処理でエラーが起きても所属だけが残らない" do
    allow(invitation).to receive(:update!).and_raise(ActiveRecord::RecordInvalid.new(invitation))
    expect { invitation.accept!(recipient) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(recipient.memberships).to be_empty
    expect(described_class.available.sole).to eq(invitation)
  end

  def verified_user
    create(:user, email_verified_at: Time.current)
  end

  def representative(target)
    Membership.create!(team: target, user: verified_user, role: "representative", joined_at: Time.current)
  end
end
