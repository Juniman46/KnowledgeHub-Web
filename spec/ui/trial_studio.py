"""Check that browsing the trial studio leaves the real team and drafts intact."""

import os
import subprocess
from uuid import uuid4

from playwright.sync_api import expect, sync_playwright

OPEN = 'button[data-action~="trial-studio#open"]'
CLOSE = 'button[data-action~="trial-studio#close"]'


def seed_member():
    email, password = f"trial-{uuid4().hex}@example.test", uuid4().hex
    subprocess.run(
        ["bin/rails", "runner", "-"],
        input="""
abort "This check requires RAILS_ENV=test" unless Rails.env.test?
Team.transaction do
  user = User.create!(email: ENV.fetch("BROWSER_EMAIL"), password: ENV.fetch("BROWSER_PASSWORD"),
                      display_name: "新人", email_verified_at: Time.current)
  attrs = { user: user, role: "member", joined_at: Time.current }
  Team.create!(name: "参加直後").memberships.create!(attrs)
  team = Team.create!(name: "記録あり")
  member = team.memberships.create!(**attrs, welcome_seen_at: Time.current)
  equipment = Category.find_or_create_by!(team_id: nil, name: "設備・備品")
  DirectShareForm.new(category_id: equipment.id, title: "備品の在庫", body: "タオルを補充しました。",
                      submission_key: SecureRandom.uuid).save!(member)
end
""",
        text=True,
        check=True,
        env=dict(os.environ, BROWSER_EMAIL=email, BROWSER_PASSWORD=password),
    )
    return email, password


def open_studio(page, welcome=False):
    trigger = page.locator(OPEN)
    if welcome:
        trigger = trigger.filter(has_text="お試しスタジオをのぞいてみる")
    trigger.click()
    dialog = page.locator(".trial-window")
    expect(dialog).to_be_visible()
    expect(dialog.locator(".trial-card:visible")).to_have_count(8)
    assert dialog.evaluate("el => el.scrollWidth <= el.clientWidth + 1")
    return dialog


def check_draft(page, action, category, body):
    page.get_by_role("link", name=action, exact=True).click()
    select = page.get_by_role("combobox", name=category, exact=True)
    title = page.get_by_label("一覧の表題", exact=True)
    text = page.get_by_label(body, exact=True)
    select.select_option(label="設備・備品")
    title.fill("明日の準備")
    text.fill("リングを用意しています。")
    if body == "相談文":
        photo = page.locator("#consultation-photo")
        expect(photo).to_be_enabled()
        photo.set_input_files("spec/fixtures/files/portrait_equipment.png")
    dialog = open_studio(page)
    dialog.locator(".trial-card .trial-title").first.click()
    expect(dialog.locator(".trial-detail:visible")).to_be_visible()
    dialog.locator(CLOSE).click()
    expect(dialog).to_be_hidden()
    expect(select.locator("option:checked")).to_have_text("設備・備品")
    expect(title).to_have_value("明日の準備")
    expect(text).to_have_value("リングを用意しています。")
    if body == "相談文":
        assert photo.evaluate("el => el.files[0].name") == "portrait_equipment.png"
    page.get_by_role("link", name="チームの記録に戻る", exact=True).click()
    expect(page.locator(".record-card")).to_have_count(1)


def check_studio(page):
    email, password = seed_member()
    page.goto("http://127.0.0.1:3000/session/new")
    page.get_by_label("メールアドレス").fill(email)
    page.get_by_label("パスワード", exact=True).fill(password)
    page.get_by_role("button", name="ログイン").click()
    page.get_by_role("link", name="参加直後", exact=True).click()
    expect(page.get_by_role("heading", name="ようこそ！", exact=True)).to_be_visible()
    expect(page.locator("form#trial-team-welcome")).to_have_attribute("method", "post")
    writes = []
    page.on("request", lambda req: writes.append(req.method) if req.method not in ("HEAD", "GET") else None)
    dialog = open_studio(page, welcome=True)
    dialog.get_by_role("button", name="レッスン", exact=True).click()
    expect(dialog.locator(".trial-card:visible")).to_have_count(2)
    dialog.get_by_role("searchbox").fill("腰が丸まる")
    expect(dialog.locator(".trial-card:visible")).to_have_count(1)
    dialog.locator("[data-trial-clear]").click()
    expect(dialog.locator(".trial-card:visible")).to_have_count(8)
    dialog.locator(".trial-card .trial-title").filter(has_text="誰や〜！笑").click()
    detail = dialog.locator(".trial-detail:visible")
    expect(detail).to_contain_text("Candy")
    reaction = detail.locator('[data-reaction="tidy"]')
    reaction.click()
    expect(reaction).to_have_attribute("aria-pressed", "true")
    dialog.locator("[data-trial-next]").click()
    expect(detail).not_to_have_attribute("data-id", "tidy")
    dialog.locator("[data-trial-list]").click()
    expect(dialog.locator(".trial-card:visible")).to_have_count(8)
    dialog.locator('.trial-card[data-id="rings"] [data-trial-photo]').click()
    zoom = dialog.locator(".trial-zoom")
    expect(zoom).to_be_visible()
    zoom.locator("img").evaluate("img => img.decode()")
    zoom.get_by_role("button", name="写真を閉じる").click()
    expect(zoom).to_be_hidden()
    assert not writes, writes
    dialog.locator('button[form="trial-team-welcome"]').click()
    expect(page.get_by_text("チームの記録はまだありません。", exact=True)).to_be_visible()
    assert writes == ["POST"], writes
    expect(page.locator(".record-card")).to_have_count(0)
    writes.clear()
    open_studio(page).locator(CLOSE).click()
    page.get_by_role("link", name="アカウントに戻る", exact=True).click()
    expect(page.get_by_role("heading", name="アカウント", exact=True)).to_be_visible()
    open_studio(page).locator(CLOSE).click()
    page.get_by_role("link", name="記録あり", exact=True).click()
    expect(page.locator(".record-card")).to_have_count(1)
    expect(page.locator(".records-search-results ~ *").locator(OPEN)).to_contain_text("初めての方")
    open_studio(page).locator(CLOSE).click()
    check_draft(page, "みんなに聞く", "カテゴリ", "相談文")
    page.set_viewport_size({"width": 1200, "height": 800})
    check_draft(page, "みんなに共有する", "主カテゴリ", "共有内容")
    assert not writes, writes


if __name__ == "__main__":
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            check_studio(browser.new_page(viewport={"width": 360, "height": 800}))
        finally:
            browser.close()
