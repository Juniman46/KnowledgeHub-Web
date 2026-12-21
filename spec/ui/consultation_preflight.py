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
REPLY = "今日の朝も同じ音がしました。"
GROUP = "この相談の続きとしてまとめる"
SKIP = "引用せずに投稿へ進む"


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


def start_draft(page, *, direct=False):
    page.get_by_role("link", name="みんなに聞く", exact=True).click()
    page.get_by_role("combobox", name="カテゴリ", exact=True).select_option(label="設備・備品")
    body = page.locator("#consultation_body")
    title = page.locator("#consultation_title")
    expect(title).to_have_value("")
    body.fill(ORIGINAL)
    if direct:
        # Without an explicit suggestion, matching must not bury the posting controls.
        page.get_by_role("button", name="投稿内容を確認", exact=True).click()
        alternatives = page.locator("details.consultation-alternatives")
        expect(alternatives).to_be_visible()
        expect(page.locator("article[data-match-id]:visible")).to_have_count(0)
        expect(page.get_by_role("button", name="この内容で投稿する")).to_be_in_viewport()
        alternatives.locator("summary").click()
        alternatives.get_by_role("button", name="記録を読む").first.click()
        dialog = page.get_by_role("dialog")
        expect(dialog).to_be_visible()
        dialog.get_by_role("button", name="下書きに戻る").click()
        expect(body).to_be_in_viewport()
        expect(body).to_have_value(ORIGINAL)
    page.get_by_role("button", name="整う", exact=True).click()
    matches = page.locator("article[data-match-id]:visible")
    expect(matches).to_have_count(2)
    # No clicks or locator scrolling until the results and both exits are on screen.
    navigation = page.locator(".consultation-navigation:visible")
    expect(navigation.get_by_role("button", name="下書きに戻る")).to_be_in_viewport()
    expect(navigation.get_by_role("button", name=SKIP)).to_be_in_viewport()
    expect(matches.first.get_by_role("heading", level=3)).to_be_in_viewport()
    expect(matches.filter(has_text=OPEN).get_by_role("button", name="この相談に返信する")).to_be_visible()
    closed = matches.filter(has_text=CLOSED)
    expect(closed).to_contain_text(RESULT)
    expect(title).not_to_have_value("")
    expect(body).to_have_value(ORIGINAL)
    check_width(page)
    return closed


def check_skip(page):
    page.locator(".consultation-navigation:visible").get_by_role("button", name=SKIP).click()
    expect(page.get_by_role("heading", name="投稿内容を確認")).to_be_visible()
    expect(page.locator(".composer-card")).to_contain_text(ORIGINAL)
    expect(page.locator("article[data-match-id]:visible")).to_have_count(0)
    expect(page.get_by_role("checkbox", name=GROUP)).to_have_count(0)
    expect(page.get_by_role("button", name="この内容で投稿する")).to_be_visible()
    page.get_by_role("button", name="戻って修正").click()
    expect(page.locator("#consultation_body")).to_have_value(ORIGINAL)


def check_reader(page, closed):
    body = page.locator("#consultation_body")
    page.locator(".consultation-navigation:visible").get_by_role("button", name="下書きに戻る").click()
    expect(body).to_be_in_viewport()
    expect(body).not_to_be_focused()
    body.fill(EDITED)
    photo = page.locator("#consultation-photo")
    photo.set_input_files("spec/fixtures/files/portrait_equipment.png")
    expect(page.get_by_alt_text("選んだ写真のサムネイル")).to_be_visible()
    editor_url = page.url
    read = closed.get_by_role("button", name="記録を読む")
    dialog = page.get_by_role("dialog")
    read.click()
    expect(dialog).to_contain_text(CLOSED)
    expect(dialog).to_contain_text(RESULT)
    expect(dialog).to_contain_text("スプリングの点検票は受付です。")
    expect(dialog.get_by_role("button", name="この記録で解決")).to_be_visible()
    assert len(page.context.pages) == 1
    assert dialog.evaluate("el => el.scrollWidth <= el.clientWidth")
    check_width(page)
    dialog.get_by_role("button", name="似た相談に戻る").click()
    expect(dialog).to_be_hidden()
    expect(read).to_be_focused()
    expect(read).to_be_in_viewport()

    read.click()
    expect(dialog).to_contain_text(RESULT)
    page.go_back()
    expect(dialog).to_be_hidden()
    expect(read).to_be_in_viewport()
    # An unavailable source must leave the draft, including the local file, intact.
    page.route("**/reader*", lambda route: route.fulfill(status=404), times=1)
    read.click()
    expect(dialog.get_by_role("alert")).to_be_visible()
    dialog.get_by_role("button", name="似た相談に戻る").click()
    expect(dialog).to_be_hidden()
    expect(page).to_have_url(editor_url)
    expect(body).to_have_value(EDITED)
    expect(photo).to_have_value(re.compile("portrait_equipment[.]png$"))


def check_reply(page):
    opening = page.locator("article[data-match-id]:visible").filter(has_text=OPEN)
    opening.get_by_role("button", name="この相談に返信する").click()
    dialog = page.get_by_role("dialog")
    expect(dialog).to_contain_text(OPEN)
    dialog.get_by_role("textbox", name="返信の本文").fill(REPLY)
    dialog.get_by_role("button", name="返信する", exact=True).click()
    expect(dialog).to_contain_text("返信を投稿しました。")
    dialog.get_by_role("button", name="似た相談に戻る").click()
    expect(dialog).to_be_hidden()
    opening.get_by_role("button", name="記録を読む").click()
    expect(dialog).to_contain_text(REPLY)
    dialog.get_by_role("button", name="下書きに戻る").click()
    expect(dialog).to_be_hidden()
    expect(page.locator("#consultation_body")).to_be_in_viewport()
    expect(page.locator("#consultation-photo")).to_have_value(re.compile("portrait_equipment[.]png$"))
    assert len(page.context.pages) == 1


def check_undo(page):
    closed = start_draft(page)
    check_skip(page)
    check_reader(page, closed)
    check_reply(page)
    body = page.locator("#consultation_body")
    expect(body).to_have_value(EDITED)
    # A source can be withdrawn in another tab. We must not lose the unsent text.
    page.route("**/consultation_resolutions", lambda route: route.fulfill(status=404), times=1)
    closed.get_by_role("button", name="この記録で解決").click()
    expect(page.get_by_text("解決を保存できませんでした。", exact=False)).to_be_visible()
    expect(body).to_have_value(EDITED)
    closed.get_by_role("button", name="記録を読む").click()
    page.get_by_role("dialog").get_by_role("button", name="この記録で解決").click()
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
    closed = start_draft(page, direct=True)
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

    closed.get_by_role("button", name="この記録を引用").click()
    extra = page.get_by_label("今回の違い・補足")
    extra.fill(EXTRA)
    page.go_back()
    expect(extra).to_be_hidden()
    page.go_forward()
    expect(extra).to_be_visible()
    expect(extra).to_have_value(EXTRA)
    page.get_by_role("button", name="引用を外す").click()
    closed.get_by_role("button", name="記録を読む").click()
    dialog = page.get_by_role("dialog")
    expect(dialog).to_contain_text(RESULT)
    dialog.get_by_role("button", name="この記録を引用").click()
    expect(dialog).to_be_hidden()
    expect(extra).to_have_value(EXTRA)
    title = page.locator("#consultation_title").input_value()
    group = page.get_by_role("checkbox", name=GROUP)
    expect(group).to_have_count(0)
    confirm = page.get_by_role("button", name="投稿内容を確認")
    confirm.click()
    expect(page.locator(".composer-card .consultation-supplement")).to_contain_text(EXTRA)
    expect(group).to_be_checked()
    expect(page.locator(".consultation-list-preview:visible")).to_contain_text("1枚にまとめる")
    page.get_by_role("button", name="戻って修正").click()
    expect(extra).to_have_value(EXTRA)
    expect(body).to_have_value(EDITED)
    confirm.click()
    page.get_by_role("button", name="この内容で投稿する").click()
    cards = page.locator(".record-card")
    expect(cards).to_have_count(2)
    expect(group).to_have_count(0)
    expect(page.locator(".consultation-list-preview:visible")).to_have_count(0)
    latest = cards.filter(has=page.get_by_role("link", name=title, exact=True))
    history = latest.locator(".consultation-thread")
    expect(history.locator("summary")).to_contain_text("これまでの相談を見る（1件）")
    history.locator("summary").click()
    check_width(page)
    history.get_by_role("link", name=CLOSED).click()
    expect(page.get_by_role("heading", name=CLOSED, exact=True)).to_be_visible()
    expect(page.locator(".record-outcome")).to_contain_text(RESULT)
    page.get_by_role("link", name="チームの記録に戻る", exact=True).click()
    expect(history.get_by_role("link", name=CLOSED)).to_be_in_viewport()
    latest.get_by_role("link", name=title, exact=True).click()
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


def check_separate_quote(page):
    closed = start_draft(page)
    opening = page.locator("article[data-match-id]:visible").filter(has_text=OPEN)
    quote = opening.get_by_role("button", name="この記録を引用")
    supplement = page.get_by_label("今回の違い・補足")
    group = page.get_by_role("checkbox", name=GROUP)
    preview = page.locator(".consultation-list-preview:visible")
    confirm = page.get_by_role("button", name="投稿内容を確認")
    edit = page.get_by_role("button", name="戻って修正")
    remove = page.get_by_role("button", name="引用を外す")
    title = page.locator("#consultation_title").input_value()
    photo = page.locator("#consultation-photo")
    photo.set_input_files("spec/fixtures/files/portrait_equipment.png")
    quote.click()
    supplement.fill(EXTRA)
    expect(group).to_have_count(0)
    confirm.click()
    expect(group).to_be_checked()
    group.uncheck()
    expect(preview).to_contain_text("今回だけ別に")
    expect(preview).to_contain_text(OPEN)
    check_width(page)
    edit.click()
    remove.click()

    # Only the source-specific supplement and grouping preference should change.
    closed.get_by_role("button", name="この記録を引用").click()
    expect(supplement).to_have_value("")
    supplement.fill("交換後の点検について")
    confirm.click()
    expect(group).to_be_checked()
    expect(preview).to_contain_text("1枚にまとめる")
    edit.click()
    remove.click()
    quote.click()
    expect(supplement).to_have_value(EXTRA)
    expect(photo).to_have_value(re.compile("portrait_equipment[.]png$"))
    expect(page.locator("#consultation_body")).to_have_value(ORIGINAL)
    expect(page.locator("#consultation_title")).to_have_value(title)
    confirm.click()
    expect(group).to_be_visible()
    expect(group).not_to_be_checked()
    expect(preview).to_contain_text("今回だけ別に")
    expect(page.locator(".composer-card")).not_to_contain_text("交換後の点検について")
    page.get_by_role("button", name="この内容で投稿する").click()
    cards = page.locator(".record-card")
    expect(cards).to_have_count(3)
    expect(page.locator(".consultation-thread")).to_have_count(0)
    expect(cards.get_by_role("heading", name=OPEN, exact=True)).to_be_visible()
    separate = cards.filter(has=page.get_by_role("link", name=title, exact=True))
    separate.locator(".record-citation-link").click()
    expect(page.get_by_role("heading", name=OPEN, exact=True)).to_be_visible()


def run_with_team(browser, *checks):
    email, password = seed_team()
    page = browser.new_page(viewport={"width": 390, "height": 844})
    try:
        page.goto("http://127.0.0.1:3000/session/new")
        page.get_by_label("メールアドレス").fill(email)
        page.get_by_label("パスワード", exact=True).fill(password)
        page.get_by_role("button", name="ログイン").click()
        page.get_by_role("link", name=TEAM).click()
        for check in checks:
            check(page)
    finally:
        page.close()


def check_preflight(browser):
    run_with_team(browser, check_undo, check_quotation)
    # Use the same two candidate records, without matching our previous test post.
    run_with_team(browser, check_separate_quote)


if __name__ == "__main__":
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            check_preflight(browser)
        finally:
            browser.close()
