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
end
""",
        text=True,
        check=True,
        env=dict(os.environ, BROWSER_TEAM=TEAM, BROWSER_EMAIL=email, BROWSER_PASSWORD=password,
                 TARGET_TITLE=TARGET_TITLE, TARGET_BODY=TARGET_BODY),
    )
    return email, password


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

    keyword.fill("見つからない架空の備品")
    search.click()
    expect(cards).to_have_count(0)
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
    body_field = page.get_by_label("対応結果", exact=True)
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
    add, undo = "助かった", "助かったを取り消す"
    button = entry.get_by_role("button", name=add if adding else undo, exact=True)
    expect(card.locator(".record-helpful-total")).to_have_text(f"助かった 合計{before}件")
    button.scroll_into_view_if_needed()
    previous_url = page.url
    position = page.evaluate("window.scrollY")
    button.click()
    expect(entry.get_by_role("button", name=undo if adding else add, exact=True)).to_be_visible()
    expect(card.locator(".record-helpful-total")).to_have_text(f"助かった 合計{after}件")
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
    expect(card.get_by_text("助かった 合計0件", exact=True)).to_be_visible()
    result = card.locator(".record-footer")
    check_list_reaction(page, card, result, 0, 1)
    check_list_reaction(page, card, result, 1, 0)
    link.click()

    body = "交換部品が届きました。"
    page.get_by_text("自分の経験を追記する", exact=True).click()
    page.get_by_label("追記の本文", exact=True).fill(body)
    page.get_by_role("button", name="追記を保存する", exact=True).click()
    outcome = page.locator("section").filter(has=page.get_by_role("heading", name="対応結果", exact=True))
    addendum = page.get_by_role("listitem").filter(has=page.get_by_text(body, exact=True))
    expect(addendum).to_be_visible()
    for entry in (outcome, addendum):
        entry.get_by_role("button", name="助かった", exact=True).click()
        expect(entry.get_by_role("button", name="助かったを取り消す", exact=True)).to_be_visible()
        expect(entry.get_by_text("1件", exact=True)).to_be_visible()

    back.click()
    expect(card.get_by_text("助かった 合計2件", exact=True)).to_be_visible()
    link.click()
    outcome.get_by_role("button", name="助かったを取り消す", exact=True).click()
    expect(outcome.get_by_text("0件", exact=True)).to_be_visible()
    expect(outcome.get_by_role("button", name="助かった", exact=True)).to_be_visible()
    expect(addendum.get_by_text("1件", exact=True)).to_be_visible()
    expect(addendum.get_by_role("button", name="助かったを取り消す", exact=True)).to_be_visible()
    back.click()
    expect(card.get_by_text("助かった 合計1件", exact=True)).to_be_visible()
    card.get_by_text("追記1件を見る", exact=True).click()
    note = card.locator(".record-addendum")
    check_list_reaction(page, card, note, 1, 0)
    check_list_reaction(page, card, result, 0, 1)
    expect(note.get_by_text(body, exact=True)).to_be_visible()
    expect(note.locator(".record-helpful-count")).to_have_text("0件")
    expect(result.locator(".record-helpful-count")).to_have_text("1件")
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
            check_record_search(page)
            check_additional_category(page)
            check_helpful_reactions(page)
            check_consultation_updates(browser)
            check_consultation_question(browser)
        finally:
            browser.close()
