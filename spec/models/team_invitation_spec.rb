require "rails_helper"

RSpec.describe TeamInvitation, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let(:team) { Team.create!(name: "北浜スタジオ") }
  let(:issuer) { representative(team) }
  let(:recipient) { create(:user, email_verified_at: Time.current) }
  let(:issued) { described_class.issue!(issuer) }
  let(:invitation) { issued.first }
  let(:token) { issued.last }

  it "招待ごとに異なるリンクを発行し、照合用のダイジェストのみを保存する" do
    freeze_time do
      expect(token).to match(/\A[A-Za-z0-9_-]{43}\z/)
      expect(invitation.reload.token_digest).to eq(Digest::SHA256.hexdigest(token))
      expect(invitation.expires_at).to eq(7.days.from_now)
      expect(described_class.issue!(issuer).last).not_to eq(token)
      expect(described_class.locate(token)).to eq(invitation)
      expect(described_class.available.where(team:).count).to eq(2)
    end
  end

  it "不正な値やダイジェストそのものから招待を開けない" do
    [ nil, [], { token: }, "", invitation.token_digest, "#{token}\n", "a" * 43 ].each do |bad_token|
      expect(described_class.locate(bad_token)).to be_nil
    end
  end

  it "参加と同時に使用済みになり、別の利用者による再使用や取り消しはできない" do
    stale = described_class.find(invitation.id)
    expect(invitation.accept!(recipient)).to eq(:joined)
    membership = recipient.memberships.active.sole
    expect(membership).to have_attributes(team:, role: "member", welcome_seen_at: nil)
    expect(invitation.reload.accepted_at).to eq(membership.joined_at)
    expect(described_class.locate(token)).to be_nil
    expect(stale.accept!(create(:user, email_verified_at: Time.current))).to eq(:unavailable)
    expect(stale.revoke!(issuer)).to be(false)
  end

  it "参加済みの代表者が開いても役割を変えず、招待を消費しない" do
    expect(invitation.accept!(issuer.user)).to eq(:already_member)
    expect(issuer.reload.role).to eq("representative")
    expect(described_class.locate(token)).to eq(invitation)
  end

  it "退会した利用者は以前の所属と権限を引き継がずに再参加する" do
    former = representative(team)
    former.update!(left_at: Time.current, welcome_seen_at: Time.current)

    expect(invitation.accept!(former.user)).to eq(:joined)
    expect(former.user.memberships.active.sole).to have_attributes(role: "member", welcome_seen_at: nil)
    expect(former.reload.left_at).to be_present
  end

  it "参加する時点でメール未認証なら所属を作らない" do
    User.where(id: recipient.id).update_all(email_verified_at: nil)
    expect(invitation.accept!(recipient)).to eq(:unavailable)
    expect(recipient.memberships).to be_empty
    expect(described_class.locate(token)).to eq(invitation)
  end

  it "期限ちょうどで無効になり、確認済みの招待からも参加できない" do
    freeze_time do
      expires_at = invitation.expires_at
      travel_to(expires_at - 1.second)
      expect(described_class.locate(token)).to eq(invitation)
      travel_to(expires_at)
      expect(described_class.locate(token)).to be_nil
      expect(invitation.accept!(recipient)).to eq(:unavailable)
    end
  end

  it "同一チームの別の代表者も取り消せるが、他チームの代表者は取り消せない" do
    stale = described_class.find(invitation.id)
    expect(invitation.revoke!(representative(Team.create!(name: "別チーム")))).to be(false)
    expect(invitation.revoke!(representative(team))).to be(true)
    expect(described_class.locate(token)).to be_nil
    expect(stale.accept!(recipient)).to eq(:unavailable)
    expect(stale.revoke!(issuer)).to be(false)
  end

  it "発行前や取り消し前に代表者でなくなった場合は操作できない" do
    actor = representative(team)
    Membership.where(id: actor.id).update_all(role: "member")

    expect(described_class.issue!(actor)).to be_nil
    expect(invitation.revoke!(actor)).to be(false)
    expect(described_class.locate(token)).to eq(invitation)
  end

  it "発行者が脱退すると発行済みの招待も無効になる" do
    expect(described_class.locate(token)).to eq(invitation)
    Membership.where(id: issuer.id).update_all(left_at: Time.current)

    expect(described_class.issue!(issuer)).to be_nil
    expect(described_class.locate(token)).to be_nil
    expect(invitation.accept!(recipient)).to eq(:unavailable)
  end

  it "発行者が別チームへ移っても元の招待で参加できない" do
    expect(invitation.issuer).to eq(issuer)
    issuer.update!(team: Team.create!(name: "別チーム"))

    expect(described_class.locate(token)).to be_nil
    expect(invitation.accept!(recipient)).to eq(:unavailable)
  end

  it "招待の更新に失敗したら所属の作成もロールバックする" do
    allow(invitation).to receive(:update!).and_raise(ActiveRecord::RecordInvalid.new(invitation))
    expect { invitation.accept!(recipient) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(recipient.memberships).to be_empty
    expect(described_class.locate(token)).to eq(invitation)
  end

  def representative(target)
    user = create(:user, email_verified_at: Time.current)
    Membership.create!(team: target, user:, role: "representative", joined_at: Time.current)
  end
end
