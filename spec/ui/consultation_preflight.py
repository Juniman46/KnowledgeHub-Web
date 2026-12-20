"""Verify the new consultation flow on mobile in a disposable Rails test DB."""

import os
import re
import subprocess
from uuid import uuid4

from playwright.sync_api import expect, sync_playwright


TEAM = "投稿前の照合を試すチーム"
CLOSED = "3番のスプリングの異音を点検"
OPEN = "3番のスプリングからカタンと鳴る件"
RESULT = "交換後に異音が止まりました。"
ORIGINAL = "3番のスプリングからカタンと音がする"
EDITED = ORIGINAL + "。朝の点検で気づいたんやけど、みんなはどう？"
EXTRA = "今回は戻すときだけです。"


def seed_team():
    email = f"preflight-{uuid4().hex}@example.test"
    password = uuid4().hex
    subprocess.run(
        ["bin/rails", "runner", "-"],
        input="""
abort "Requires a test DB without external AI" unless Rails.env.test? && ENV["TEXT_POLISHER_OPENAI_ENABLED"] != "1"
Team.transaction do
  team = Team.create!(name: ENV.fetch("BROWSER_TEAM"))
  add_member = lambda do |name, email|
    user = User.create!(email: email, display_name: name, password: ENV.fetch("BROWSER_PASSWORD"),
                        email_verified_at: Time.current)
    team.memberships.create!(user: user, role: "member", joined_at: Time.current, welcome_seen_at: Time.current)
  end
  member = add_member.call("テスター", ENV.fetch("BROWSER_EMAIL"))
  peer = add_member.call("ユイ", "#{SecureRandom.uuid}@example.test")
  category = Category.find_or_create_by!(name: "設備・備品", team_id: nil)
  create_consultation = lambda do |title|
    ConsultationForm.new(category_id: category.id, title: title, body: "3番のスプリングから変な音がします。",
                         submission_key: SecureRandom.uuid).save!(peer)
  end
  source = create_consultation.call(ENV.fetch("CLOSED_CASE"))
  reply = RecordEntry.publish!(record: source, membership: member, kind: "reply", body: "スプリングの点検票は受付です。")
  review = OutcomeReplyReview.issue(source, peer, [reply])
  abort unless source.complete_consultation!(membership: peer, body: ENV.fetch("RESULT"), reply_review: review) == :completed
  create_consultation.call(ENV.fetch("OPEN_CASE"))
end
""",
        text=True, check=True,
        env=dict(os.environ, BROWSER_TEAM=TEAM, BROWSER_EMAIL=email, BROWSER_PASSWORD=password,
                 CLOSED_CASE=CLOSED, OPEN_CASE=OPEN, RESULT=RESULT),
    )
    return email, password


def check_width(page):
    assert page.evaluate("document.documentElement.scrollWidth <= window.innerWidth"), page.url


def start_draft(page):
    page.get_by_role("link", name="みんなに聞く", exact=True).click()
    page.get_by_role("combobox", name="カテゴリ", exact=True).select_option(label="設備・備品")
    body = page.locator("#consultation_body")
    title = page.locator("#consultation_title")
    expect(title).to_have_value("")
    body.fill(ORIGINAL)
    page.get_by_role("button", name="整う", exact=True).click()
    matches = page.locator("article[data-match-id]:visible")
    expect(matches).to_have_count(2)
    expect(matches.filter(has_text=OPEN).get_by_role("link", name="この相談に返信する")).to_be_visible()
    closed = matches.filter(has_text=CLOSED)
    expect(closed).to_contain_text(RESULT)
    expect(title).not_to_have_value("")
    expect(body).to_have_value(ORIGINAL)
    check_width(page)
    return closed


def check_undo(page):
    closed = start_draft(page)
    body = page.locator("#consultation_body")
    body.fill(EDITED)
    with page.context.expect_page() as opened:
        page.get_by_role("link", name="この相談に返信する").click()
    discussion = opened.value
    expect(discussion).to_have_url(re.compile(r"#reply_body$"))
    expect(discussion.locator("#reply_body")).to_be_editable()
    discussion.close()
    expect(body).to_have_value(EDITED)
    # A source can be withdrawn in another tab. We must not lose the unsent text.
    page.route("**/consultation_resolutions", lambda route: route.fulfill(status=404), times=1)
    closed.get_by_role("button", name="この記録で解決した").click()
    expect(page.get_by_text("解決を保存できませんでした。", exact=False)).to_be_visible()
    expect(body).to_have_value(EDITED)
    closed.get_by_role("button", name="この記録で解決した").click()
    expect(page.get_by_role("heading", name="投稿せずに解決しました")).to_be_visible()
    original = page.locator("details").filter(has=page.locator("summary", has_text="入力した原文を見る"))
    original.locator("summary").click()
    expect(original).to_contain_text(ORIGINAL)
    expect(original).not_to_contain_text(EDITED)
    expect(page.locator(".resolution-count")).to_contain_text("1件")
    check_width(page)
    page.get_by_role("button", name="解決を取り消して下書きに戻る").click()
    expect(body).to_have_value(EDITED)
    expect(page.get_by_label("今回の違い・補足")).to_be_visible()
    page.get_by_role("link", name="チームの記録に戻る", exact=True).click()
    expect(page.locator(".record-card")).to_have_count(2)
    expect(page.get_by_role("link", name="投稿せずに解決した相談")).to_have_count(0)


def check_quotation(page):
    closed = start_draft(page)
    body = page.locator("#consultation_body")
    body.fill(EDITED)
    original = page.locator("details:visible").filter(has=page.locator("summary", has_text="入力した原文を見る"))
    original.locator("summary").click()
    expect(original).to_contain_text(ORIGINAL)
    expect(original).not_to_contain_text(EDITED)
    page.get_by_role("button", name="表題だけ採用").click()
    expect(body).to_have_value(ORIGINAL)
    page.get_by_role("button", name="手直しした文章に戻す").click()
    expect(body).to_have_value(EDITED)

    closed.get_by_role("button", name="この記録を引用する").click()
    extra = page.get_by_label("今回の違い・補足")
    extra.fill(EXTRA)
    page.go_back()
    expect(extra).to_be_hidden()
    page.go_forward()
    expect(extra).to_be_visible()
    expect(extra).to_have_value(EXTRA)
    page.get_by_role("button", name="引用を外す").click()
    closed.get_by_role("button", name="この記録を引用する").click()
    expect(extra).to_have_value(EXTRA)
    confirm = page.get_by_role("button", name="投稿内容を確認")
    confirm.click()
    expect(page.locator(".composer-card .consultation-supplement")).to_contain_text(EXTRA)
    page.get_by_role("button", name="戻って修正").click()
    expect(extra).to_have_value(EXTRA)
    expect(body).to_have_value(EDITED)
    confirm.click()
    page.get_by_role("button", name="この内容で投稿する").click()
    expect(page.locator(".record-original > .consultation-body")).to_have_text(EDITED)
    supplement = page.locator(".consultation-supplement")
    expect(supplement).to_contain_text(EXTRA)
    expect(supplement).to_contain_text(re.compile(r"追記\s*\d{4}/\d{2}/\d{2} \d{2}:\d{2}"))
    citation = page.locator("details.consultation-citation")
    if citation.get_attribute("open") is None:
        citation.locator("summary").click()
    expect(citation).to_contain_text(CLOSED)
    expect(citation).to_contain_text(RESULT)
    expect(citation).to_contain_text("点検票")
    check_width(page)


def check_preflight(browser):
    email, password = seed_team()
    page = browser.new_page(viewport={"width": 390, "height": 844})
    try:
        page.goto("http://127.0.0.1:3000/session/new")
        page.get_by_label("メールアドレス").fill(email)
        page.get_by_label("パスワード", exact=True).fill(password)
        page.get_by_role("button", name="ログイン").click()
        page.get_by_role("link", name=TEAM).click()
        check_undo(page)
        check_quotation(page)
    finally:
        page.close()


if __name__ == "__main__":
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            check_preflight(browser)
        finally:
            browser.close()
