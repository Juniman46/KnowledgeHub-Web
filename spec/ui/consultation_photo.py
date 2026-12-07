"""Run against a local Rails test server and its disposable database."""

import os
import re
import subprocess
from io import BytesIO
from pathlib import Path
from uuid import uuid4

from PIL import Image
from playwright.sync_api import expect, sync_playwright

PORTRAIT = Path("spec/fixtures/files/portrait_equipment.png")
LANDSCAPE = Path("script/fixtures/issue_36_equipment.png")
CATEGORY = "設備・備品"
BODY = "架空の設備の上下を確認します。\n交換部品はありますか？"
TEAM = "写真のブラウザーテスト用チーム"


def create_test_member():
    email = f"browser-{uuid4().hex}@example.test"
    password = uuid4().hex
    subprocess.run(
        ["bin/rails", "runner", "-"],
        input="""
abort "This check requires RAILS_ENV=test" unless Rails.env.test?
Team.transaction do
  team = Team.create!(name: ENV.fetch("BROWSER_TEAM"))
  user = User.create!(email: ENV.fetch("BROWSER_EMAIL"), password: ENV.fetch("BROWSER_PASSWORD"),
                      display_name: "架空の利用者", email_verified_at: Time.current)
  team.memberships.create!(user: user, role: "member", joined_at: Time.current, welcome_seen_at: Time.current)
  Category.find_or_create_by!(name: "設備・備品")
end
""",
        text=True,
        check=True,
        env=dict(os.environ, BROWSER_TEAM=TEAM, BROWSER_EMAIL=email, BROWSER_PASSWORD=password),
    )
    return email, password


def enter_consultation(page, title):
    page.get_by_role("link", name="みんなに聞く").click()
    page.get_by_label("カテゴリ").select_option(label=CATEGORY)
    page.get_by_label("一覧の表題").fill(title)
    page.get_by_label("相談文").fill(BODY)


def confirm_photo(page, fixture):
    picker = page.get_by_label("写真を添付（任意）")
    expect(picker).to_be_enabled()
    picker.set_input_files(fixture)
    page.get_by_role("button", name="投稿内容を確認").click()
    image = page.get_by_alt_text("投稿する相談写真のプレビュー")
    expect(image).to_be_visible()
    return image


def verify_portrait(image):
    image.evaluate("(img) => img.decode()")
    assert image.evaluate("(img) => [img.naturalWidth, img.naturalHeight]") == [300, 600]
    box = image.bounding_box()
    assert abs(box["height"] - 2 * box["width"]) <= 2, box

    # Check the actual rendered upper-left and lower-right markers, not just the image source.
    with Image.open(BytesIO(image.screenshot())) as rendered, Image.open(PORTRAIT) as original:
        for x, y in [(0.10, 0.03), (0.90, 0.97)]:
            actual = rendered.convert("RGB").getpixel((int(x * rendered.width), int(y * rendered.height)))
            expected = original.getpixel((int(x * original.width), int(y * original.height)))
            assert actual == expected, (x, y, actual, expected)


def submit_and_return(page, title, with_photo):
    page.get_by_role("button", name="この内容で投稿する").click()
    expect(page.get_by_role("heading", name=title, exact=True)).to_be_visible()
    expect(page).to_have_url(re.compile(r"/teams/\d+/records/\d+\?sort=title$"))
    expect(page.get_by_text(BODY, exact=True)).to_be_visible()
    saved_photo = page.get_by_alt_text("相談に添えた写真")
    if with_photo:
        expect(saved_photo).to_be_visible()
        verify_portrait(saved_photo)
    else:
        expect(saved_photo).to_have_count(0)
    page.get_by_role("link", name="チームの記録に戻る").click()
    expect(page.get_by_role("link", name="表題順")).to_have_attribute("aria-current", "true")


def check_consultation_photos():
    email, password = create_test_member()
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            page = browser.new_page(viewport={"width": 390, "height": 844}, device_scale_factor=1)
            page.goto("http://127.0.0.1:3000/session/new")
            page.get_by_label("メールアドレス").fill(email)
            page.get_by_label("パスワード", exact=True).fill(password)
            page.get_by_role("button", name="ログイン").click()
            page.get_by_role("link", name=TEAM).click()
            page.get_by_role("link", name="表題順").click()

            text_title = "写真を外した相談"
            enter_consultation(page, text_title)
            verify_portrait(confirm_photo(page, PORTRAIT))
            page.get_by_role("button", name="戻って修正").click()
            expect(page.get_by_label("一覧の表題")).to_have_value(text_title)
            expect(page.get_by_label("相談文")).to_have_value(BODY)
            expect(page.get_by_label("カテゴリ").locator("option:checked")).to_have_text(CATEGORY)
            page.get_by_role("button", name="投稿内容を確認").click()
            page.get_by_role("button", name="写真を外して修正").click()
            expect(page.get_by_label("写真を添付（任意）")).to_have_value("")
            page.get_by_role("button", name="投稿内容を確認").click()
            submit_and_return(page, text_title, with_photo=False)

            photo_title = "写真を添えた相談"
            enter_consultation(page, photo_title)
            landscape = confirm_photo(page, LANDSCAPE)
            assert landscape.evaluate("(img) => [img.naturalWidth, img.naturalHeight]") == [176, 110]
            page.get_by_role("button", name="戻って修正").click()
            verify_portrait(confirm_photo(page, PORTRAIT))
            submit_and_return(page, photo_title, with_photo=True)
        finally:
            browser.close()


if __name__ == "__main__":
    check_consultation_photos()
