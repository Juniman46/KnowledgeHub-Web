"""Verify mobile record search, category navigation, and helpful reactions."""

import os
import re
import subprocess
from urllib.parse import urlsplit
from uuid import uuid4

from playwright.sync_api import expect, sync_playwright
from consultation_question import check_consultation_question
from consultation_updates import check_consultation_updates

TEAM = "キーワード検索のテスト用チーム"
EQUIPMENT = "設備・備品"
KEYWORD = "交換窓口"
TARGET_TITLE = "直接共有の本番テスト（12月10日・備品の交換窓口）"
TARGET_BODY = "架空の備品について購入店に問い合わせ、交換窓口が分かりました。部品の交換はまだ行っていません。"


def seed_search_team():
    email = f"search-{uuid4().hex}@example.test"
    password = uuid4().hex
    subprocess.run(
        ["bin/rails", "runner", "-"],
        input="""
abort "This check requires RAILS_ENV=test" unless Rails.env.test?
Team.transaction do
  team = Team.create!(name: ENV.fetch("BROWSER_TEAM"))
  user = User.create!(email: ENV.fetch("BROWSER_EMAIL"), password: ENV.fetch("BROWSER_PASSWORD"),
                      display_name: "検索テスター", email_verified_at: Time.current)
  member = team.memberships.create!(user: user, role: "member", joined_at: Time.current, welcome_seen_at: Time.current)
  equipment = Category.find_or_create_by!(name: "設備・備品")
  customer = Category.find_or_create_by!(name: "お客様対応")
  share = lambda do |category, title, body|
    DirectShareForm.new(category_id: category.id, title: title, body: body, submission_key: SecureRandom.uuid).save!(member)
  end
  15.times do |index|
    if index == 7
      share.call(equipment, ENV.fetch("TARGET_TITLE"), ENV.fetch("TARGET_BODY"))
    else
      share.call(equipment, "備品の対応記録 #{index + 1}", "修理前に交換窓口を確認した。")
    end
  end
  share.call(equipment, "貸出時計", "電池の在庫を確認した。")
  share.call(customer, "受付での案内", "交換窓口をお客様に案内した。")

  # Persist a fixed proposal through the normal completion path without calling AI.
  sender = User.create!(email: "#{SecureRandom.uuid}@example.test", password: SecureRandom.hex,
                        display_name: "Candy", email_verified_at: Time.current)
  peer = team.memberships.create!(user: sender, role: "member", joined_at: Time.current)
  consult = lambda do |title, body|
    ConsultationForm.new(category_id: customer.id, title: title, body: body, submission_key: SecureRandom.uuid).save!(member)
  end
  body = "レッスンの後に貸出用マットを一枚ずつ広げて表と裏を拭き、両面が乾いたことを確認して丸めました。"
  body += "受付で貸出枚数と返却枚数が一致していることを確認してから、入口の棚に返却しました。"
  body += "ただし、濡れたマットは棚に戻さず、奥の乾燥ラックに掛けました。"
  share.call(customer, "貸出品の返却案内", body)
  consult.call("確認中の貸出品", "返却場所を教えてください。\\nマット\\nリング\\nボール\\nタオル\\nブロック")
  record = consult.call("貸出マットの返却場所", "マットはどこに戻しますか？")
  reply = RecordEntry.publish!(record: record, membership: peer, kind: "reply", body: "ラックの目印は青いシールです。")
  memo = RecordEntry.publish!(record: record, membership: member, kind: "progress", body: body)
  versions = [reply.latest_version, memo.latest_version]
  fields = { proposed_texts: versions.map(&:body), lead_index: 1, result_confirmed: true }
  proposal = OutcomeProposal.polished(record, member, versions, fields, order: [0, 1])
  review = OutcomeReplyReview.issue(record, member, [reply])
  abort unless record.complete_consultation!(membership: member, body: nil, reply_review: review, proposal: proposal) == :completed
end
""",
        text=True,
        check=True,
        env=dict(os.environ, BROWSER_TEAM=TEAM, BROWSER_EMAIL=email, BROWSER_PASSWORD=password,
                 TARGET_TITLE=TARGET_TITLE, TARGET_BODY=TARGET_BODY),
    )
    return email, password


def check_completed_cards(page):
    def card(title):
        return page.locator(".record-card").filter(has=page.get_by_role("link", name=title, exact=True))

    completed = card("貸出マットの返却場所")
    shared = card("貸出品の返却案内")
    expect(completed.locator(".record-status")).to_have_text("完結済み")
    expect(completed.locator(".record-result-label")).to_have_text("対応結果")
    expect(completed.get_by_role("button", name="助かった", exact=True)).to_be_visible()
    expect(shared.locator(".record-status")).to_have_text("共有")
    expect(shared.locator(".record-result-label")).to_have_text("共有内容")
    expect(shared.get_by_role("button", name="いいね", exact=True)).to_be_visible()
    summary = completed.locator(".record-summary")
    details = completed.locator("details.record-supplements")
    toggle = details.locator("summary")
    expect(summary.locator("strong")).to_have_text("【結果】")
    expect(summary).to_contain_text("乾燥ラックに掛けました。")
    expect(toggle).to_contain_text("補足を見る")
    expect(toggle).to_contain_text("1件")
    expect(toggle).to_contain_text("Candy")
    expect(shared.locator("details.record-supplements")).to_have_count(0)
    for width in (320, 390):
        page.set_viewport_size({"width": width, "height": 844})
        for result in (summary, shared.locator(".record-summary")):
            assert result.evaluate("p => p.scrollHeight <= p.clientHeight + 1")
        assert card("確認中の貸出品").locator(".record-summary").evaluate("p => p.scrollHeight > p.clientHeight")
        # A newline after the heading would put the first character on the next line.
        assert summary.evaluate("""p => {
          const heading = p.querySelector('strong');
          const node = heading.nextSibling;
          const glyph = document.createRange();
          const start = node.textContent.search(/\\S/);
          glyph.setStart(node, start);
          glyph.setEnd(node, start + 1);
          return glyph.getBoundingClientRect().top < heading.getBoundingClientRect().bottom;
        }""")
        expect(details.locator("p")).to_be_hidden()
        toggle.click()
        expect(details.locator("p")).to_be_visible()
        assert page.evaluate("document.documentElement.scrollWidth <= window.innerWidth")
        toggle.press("Enter")
        expect(details.locator("p")).to_be_hidden()

    keyword = page.get_by_role("searchbox", name="キーワード", exact=True)
    keyword.fill("青いシール")
    page.get_by_role("button", name="検索", exact=True).click()
    expect(details.locator("mark")).to_have_text("青いシール")
    expect(details.locator("mark")).to_be_visible()
    page.get_by_role("link", name="検索を解除", exact=True).click()
    expect(keyword).to_have_value("")
    expect(details.locator("p")).to_be_hidden()


def check_record_search(page):
    cards = page.locator(".record-card")
    category = page.get_by_role("link", name=EQUIPMENT, exact=True)
    keyword = page.get_by_role("searchbox", name="キーワード", exact=True)
    search = page.get_by_role("button", name="検索", exact=True)
    category.click()
    expect(cards).to_have_count(16)
    keyword.fill(KEYWORD)
    search.click()
    expect(cards).to_have_count(15)
    expect(page.locator("[data-record-search-landing]")).to_be_focused()
    expect(page.locator(".records-result-count")).to_be_in_viewport()
    expect(cards.first.get_by_role("heading")).to_be_in_viewport()
    target = cards.filter(has=page.get_by_role("link", name=TARGET_TITLE, exact=True))
    expect(cards.nth(7)).to_contain_text(TARGET_TITLE)
    expect(target).not_to_be_in_viewport()
    card_id = target.get_attribute("id")
    assert card_id and re.fullmatch(r"record_\d+", card_id), card_id
    target.get_by_role("link", name=TARGET_TITLE, exact=True).click()
    expect(page.get_by_role("heading", name=TARGET_TITLE, exact=True)).to_be_visible()
    expect(page.get_by_text(TARGET_BODY, exact=True)).to_be_visible()

    page.get_by_role("link", name="チームの記録に戻る", exact=True).click()
    expect(page).to_have_url(re.compile(rf"#{card_id}$"))
    expect(category).to_have_attribute("aria-current", "true")
    expect(keyword).to_have_value(KEYWORD)
    expect(cards).to_have_count(15)
    expect(target).to_be_in_viewport(ratio=0.8)
    expect(page.locator("[data-record-search-landing]")).not_to_be_focused()

    keyword.fill("見つからない架空の備品")
    keyword.press("Enter")
    expect(cards).to_have_count(0)
    expect(page.locator("[data-record-search-landing]")).to_be_focused()
    expect(page.get_by_text("「見つからない架空の備品」に一致する記録はありません。")).to_be_in_viewport()
    page.get_by_role("link", name="みんなに聞く", exact=True).click()
    selected = page.get_by_role("combobox", name="カテゴリ", exact=True).locator("option:checked")
    expect(selected).to_have_text(EQUIPMENT)


def check_additional_category(page):
    customer = "お客様対応"
    title = "交換品の受け渡し案内"
    body = "届いた備品の受け渡し方法をお客様に案内した。"
    page.get_by_role("link", name="チームの記録に戻る", exact=True).click()
    page.get_by_role("link", name="みんなに共有する", exact=True).click()
    primary = page.get_by_role("combobox", name="主カテゴリ", exact=True)
    equipment_box = page.get_by_role("checkbox", name=EQUIPMENT, exact=True)
    customer_box = page.get_by_role("checkbox", name=customer, exact=True)
    expect(primary.locator("option:checked")).to_have_text(EQUIPMENT)
    expect(equipment_box).to_be_disabled()
    customer_box.check()
    primary.select_option(label=customer)
    expect(customer_box).to_be_disabled()
    expect(customer_box).not_to_be_checked()
    equipment_box.check()

    title_field = page.get_by_label("一覧の表題", exact=True)
    body_field = page.get_by_label("共有内容", exact=True)
    title_field.fill(title)
    body_field.fill(body)
    expect(page.get_by_role("button", name="整う", exact=True)).to_have_count(0)
    expect(page.locator("#polish-hint")).to_have_count(0)
    expect(title_field).to_have_value(title)
    expect(body_field).to_have_value(body)
    expect(primary.locator("option:checked")).to_have_text(customer)
    expect(equipment_box).to_be_checked()
    page.get_by_role("button", name="共有内容を確認", exact=True).click()
    expect(page.get_by_text(f"主カテゴリ · {customer}", exact=True)).to_be_visible()
    expect(page.get_by_text(f"追加カテゴリ · {EQUIPMENT}", exact=True)).to_be_visible()
    page.get_by_role("button", name="この内容で共有する", exact=True).click()
    expect(page).to_have_url(re.compile(r"/teams/\d+/records/\d+(?:\?.*)?$"))
    expect(page.get_by_role("heading", name=title, exact=True)).to_be_visible()
    saved_path = urlsplit(page.url).path
    for category in (customer, EQUIPMENT):
        page.get_by_role("link", name="チームの記録に戻る", exact=True).click()
        if category == customer:
            expect(page.get_by_role("searchbox", name="キーワード")).to_have_value("見つからない架空の備品")
            expect(page.get_by_role("link", name=EQUIPMENT, exact=True)).to_have_attribute("aria-current", "true")
            page.get_by_role("link", name="検索を解除", exact=True).click()
            expect(page.get_by_role("searchbox", name="キーワード")).to_have_value("")
        page.get_by_role("link", name=category, exact=True).click()
        expect(page.get_by_role("link", name=category, exact=True)).to_have_attribute("aria-current", "true")
        saved_link = page.get_by_role("link", name=title, exact=True)
        expect(saved_link).to_have_count(1)
        expect(page.locator(".record-card").filter(has=saved_link).locator(".record-category-extra")).to_have_text(EQUIPMENT)
        saved_link.click()
        expect(page).to_have_url(re.compile(rf"{re.escape(saved_path)}(?:\?.*)?$"))
        expect(page.get_by_text(body, exact=True)).to_be_visible()


def check_list_reaction(page, card, entry, before, after):
    adding = before < after
    add, undo = "いいね", "いいねを取り消す"
    button = entry.get_by_role("button", name=add if adding else undo, exact=True)
    expect(card.locator(".record-helpful-total")).to_have_text(f"「いいね」合計 {before}件（コメント分を含む）")
    button.scroll_into_view_if_needed()
    previous_url = page.url
    position = page.evaluate("window.scrollY")
    button.click()
    expect(entry.get_by_role("button", name=undo if adding else add, exact=True)).to_be_visible()
    expect(card.locator(".record-helpful-total")).to_have_text(f"「いいね」合計 {after}件（コメント分を含む）")
    expect(page).to_have_url(previous_url)
    assert abs(page.evaluate("window.scrollY") - position) <= 1
    assert page.evaluate("document.documentElement.scrollWidth <= window.innerWidth")


def check_helpful_reactions(page):
    back = page.get_by_role("link", name="チームの記録に戻る", exact=True)
    keyword = page.get_by_role("searchbox", name="キーワード", exact=True)
    category = page.get_by_role("link", name=EQUIPMENT, exact=True)
    link = page.get_by_role("link", name=TARGET_TITLE, exact=True)
    card = page.locator(".record-card").filter(has=link)
    back.click()
    expect(category).to_have_attribute("aria-current", "true")
    keyword.fill(KEYWORD)
    page.get_by_role("button", name="検索", exact=True).click()
    expect(page.locator(".record-card")).to_have_count(15)
    expect(card.get_by_text("「いいね」合計 0件（コメント分を含む）", exact=True)).to_be_visible()
    result = card.locator(".record-footer")
    check_list_reaction(page, card, result, 0, 1)
    check_list_reaction(page, card, result, 1, 0)
    link.click()

    body = "交換部品が届きました。"
    page.get_by_text("コメントする", exact=True).click()
    page.get_by_label("コメントの本文", exact=True).fill(body)
    page.get_by_role("button", name="コメントを投稿する", exact=True).click()
    outcome = page.locator("section").filter(has=page.get_by_role("heading", name="共有内容", exact=True))
    addendum = page.get_by_role("listitem").filter(has=page.get_by_text(body, exact=True))
    expect(addendum).to_be_visible()
    for entry in (outcome, addendum):
        entry.get_by_role("button", name="いいね", exact=True).click()
        expect(entry.get_by_role("button", name="いいねを取り消す", exact=True)).to_be_visible()
        expect(entry.get_by_text("1件", exact=True)).to_be_visible()

    back.click()
    expect(card.get_by_text("「いいね」合計 2件（コメント分を含む）", exact=True)).to_be_visible()
    link.click()
    outcome.get_by_role("button", name="いいねを取り消す", exact=True).click()
    expect(outcome.get_by_text("0件", exact=True)).to_be_visible()
    expect(outcome.get_by_role("button", name="いいね", exact=True)).to_be_visible()
    expect(addendum.get_by_text("1件", exact=True)).to_be_visible()
    expect(addendum.get_by_role("button", name="いいねを取り消す", exact=True)).to_be_visible()
    back.click()
    expect(card.get_by_text("「いいね」合計 1件（コメント分を含む）", exact=True)).to_be_visible()
    card.get_by_text("コメント1件を見る", exact=True).click()
    expect(card.get_by_text("コメント1件を閉じる", exact=True)).to_be_visible()
    note = card.locator(".record-addendum")
    check_list_reaction(page, card, note, 1, 0)
    check_list_reaction(page, card, result, 0, 1)
    expect(note.get_by_text(body, exact=True)).to_be_visible()
    expect(note.locator(".record-helpful-count")).to_have_text("このコメントへのいいね 0件")
    expect(result.locator(".record-helpful-count")).to_have_text("この投稿へのいいね 1件")
    expect(keyword).to_have_value(KEYWORD)
    expect(category).to_have_attribute("aria-current", "true")


if __name__ == "__main__":
    email, password = seed_search_team()
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            page = browser.new_page(viewport={"width": 390, "height": 844})
            page.goto("http://127.0.0.1:3000/session/new")
            page.get_by_label("メールアドレス").fill(email)
            page.get_by_label("パスワード", exact=True).fill(password)
            page.get_by_role("button", name="ログイン").click()
            page.get_by_role("link", name=TEAM, exact=True).click()
            check_completed_cards(page)
            check_record_search(page)
            check_additional_category(page)
            check_helpful_reactions(page)
            check_consultation_updates(browser)
            check_consultation_question(browser)
        finally:
            browser.close()
