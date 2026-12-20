"""Run against a local Rails test server and its disposable database."""

import os
import re
import subprocess
from io import BytesIO
from pathlib import Path
from uuid import uuid4

from consultation_preflight import check_preflight
from PIL import Image
from playwright.sync_api import expect, sync_playwright

PORTRAIT = Path("spec/fixtures/files/portrait_equipment.png")
LANDSCAPE = Path("script/fixtures/issue_36_equipment.png")
CATEGORY = "設備・備品"
CUSTOMER_CATEGORY = "お客様対応"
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
  Category.find_or_create_by!(name: "お客様対応")
end
""",
        text=True,
        check=True,
        env=dict(os.environ, BROWSER_TEAM=TEAM, BROWSER_EMAIL=email, BROWSER_PASSWORD=password),
    )
    return email, password


def enter_consultation(page, title, category=CATEGORY):
    page.get_by_role("link", name="みんなに聞く").click()
    page.get_by_role("combobox", name="カテゴリ", exact=True).select_option(label=category)
    page.get_by_label("一覧の表題").fill(title)
    page.get_by_label("相談文").fill(BODY)


def check_editor_widths(page):
    form = page.locator("form").filter(has=page.get_by_label("写真を添付（任意）"))
    original_size = page.viewport_size
    for width in (320, 360, 375, 390, 414):
        page.set_viewport_size({"width": width, "height": original_size["height"]})
        assert page.evaluate("document.documentElement.scrollWidth <= window.innerWidth"), width
        overflow = form.evaluate("""form => {
            const bounds = form.getBoundingClientRect()
            return [...form.querySelectorAll('input, textarea, select, button, img, p, label')]
                .filter(el => {
                    const rect = el.getBoundingClientRect()
                    return rect.width && (rect.left < bounds.left - 1 || rect.right > bounds.right + 1)
                })
                .map(el => el.id || el.name || el.tagName)
        }""")
        assert not overflow, (width, overflow)
    page.set_viewport_size(original_size)


def check_photo_picker(page):
    picker = page.get_by_label("写真を添付（任意）")
    thumbnail = page.get_by_alt_text("選んだ写真のサムネイル")
    expect(picker).to_be_enabled()
    expect(thumbnail).to_be_hidden()
    check_editor_widths(page)
    picker.set_input_files({
        "name": "equipment_" + "a" * 180 + ".png",
        "mimeType": "image/png",
        "buffer": PORTRAIT.read_bytes(),
    })
    expect(thumbnail).to_be_visible()
    check_editor_widths(page)
    page.get_by_role("button", name="写真を外す", exact=True).click()
    expect(picker).to_have_value("")
    expect(thumbnail).to_be_hidden()


def confirm_photo(page, fixture):
    picker = page.get_by_label("写真を添付（任意）")
    expect(picker).to_be_enabled()
    picker.set_input_files(fixture)
    page.get_by_role("button", name="投稿内容を確認").click()
    image = page.get_by_alt_text("投稿する相談写真のプレビュー")
    expect(image).to_be_visible()
    return image


def verify_portrait(image, *, thumbnail=False):
    image.scroll_into_view_if_needed()
    image.evaluate("(img) => img.decode()")
    width, height = image.evaluate("(img) => [img.naturalWidth, img.naturalHeight]")
    expected_size = (120, 240) if thumbnail else (300, 600)
    assert (width, height) == expected_size, (width, height)
    box = image.bounding_box()
    assert abs(box["height"] - 2 * box["width"]) <= 2, box

    # Check the actual rendered upper-left and lower-right markers, not just the image source.
    with Image.open(BytesIO(image.screenshot())) as rendered, Image.open(PORTRAIT) as original:
        for x, y in [(0.10, 0.03), (0.90, 0.97)]:
            actual = rendered.convert("RGB").getpixel((int(x * rendered.width), int(y * rendered.height)))
            expected = original.getpixel((int(x * original.width), int(y * original.height)))
            # Resampling the smaller thumbnail can slightly blend the marker edges.
            max_delta = 32 if thumbnail else 0
            assert max(abs(a - b) for a, b in zip(actual, expected)) <= max_delta, (x, y, actual, expected)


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


def remove_published_photo(page, title):
    card = page.get_by_role("listitem").filter(has=page.get_by_role("heading", name=title, exact=True))
    thumbnail = card.get_by_alt_text("相談写真のサムネイル")
    verify_portrait(thumbnail, thumbnail=True)
    thumbnail_url = thumbnail.evaluate("(img) => img.currentSrc")
    detail = card.get_by_role("link", name=title, exact=True).evaluate("(link) => link.href")
    thumbnail.click()
    expect(page).to_have_url(detail)
    photo = page.get_by_alt_text("相談に添えた写真")
    verify_portrait(photo)
    photo_url = photo.evaluate("(img) => img.currentSrc")
    assert thumbnail_url != photo_url

    remove = page.get_by_role("link", name="写真を外す", exact=True)
    remove.click()
    expect(page.get_by_role("heading", name="写真を外しますか？")).to_be_visible()
    verify_portrait(page.get_by_alt_text("取り外す写真"))
    page.get_by_role("link", name="キャンセル").click()
    expect(page.get_by_role("heading", name=title, exact=True)).to_be_visible()
    verify_portrait(photo)

    remove.click()
    page.get_by_role("button", name="写真だけ外す").click()
    expect(page.get_by_role("heading", name=title, exact=True)).to_be_visible()
    expect(page.get_by_text(BODY, exact=True)).to_be_visible()
    expect(photo).to_have_count(0)
    expect(remove).to_have_count(0)
    for old_url in (photo_url, thumbnail_url):
        assert page.request.get(old_url).status == 404, old_url

    page.get_by_role("link", name="チームの記録に戻る").click()
    expect(page.get_by_role("link", name="表題順")).to_have_attribute("aria-current", "true")
    expect(card.get_by_text(BODY, exact=True)).to_be_visible()
    expect(thumbnail).to_have_count(0)


def check_category_filter(page, equipment_title):
    cards = page.locator(".record-card")
    expect(cards).to_have_count(2)
    page.get_by_role("link", name=CATEGORY, exact=True).click()
    expect(cards).to_have_count(1)
    expect(cards.get_by_role("link", name=equipment_title, exact=True)).to_be_visible()
    page.get_by_role("link", name="みんなに聞く").click()
    category = page.get_by_role("combobox", name="カテゴリ", exact=True)
    expect(category.locator("option:checked")).to_have_text(CATEGORY)
    page.get_by_role("link", name="チームの記録に戻る").click()
    page.get_by_role("link", name="すべて", exact=True).click()
    expect(cards).to_have_count(2)
    page.get_by_role("link", name="みんなに聞く").click()
    expect(category).to_have_value("")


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
            expect(page.get_by_role("link", name="表題順")).to_have_attribute("aria-current", "true")
            enter_consultation(page, text_title)
            check_photo_picker(page)
            verify_portrait(confirm_photo(page, PORTRAIT))
            page.get_by_role("button", name="戻って修正").click()
            expect(page.get_by_label("一覧の表題")).to_have_value(text_title)
            expect(page.get_by_label("相談文")).to_have_value(BODY)
            expect(page.get_by_role("combobox", name="カテゴリ", exact=True).locator("option:checked")).to_have_text(CATEGORY)
            page.get_by_role("button", name="投稿内容を確認").click()
            page.get_by_role("button", name="写真を外して修正").click()
            expect(page.get_by_label("写真を添付（任意）")).to_have_value("")
            page.get_by_role("button", name="投稿内容を確認").click()
            submit_and_return(page, text_title, with_photo=False)

            photo_title = "写真を添えた相談"
            enter_consultation(page, photo_title, category=CUSTOMER_CATEGORY)
            landscape = confirm_photo(page, LANDSCAPE)
            assert landscape.evaluate("(img) => [img.naturalWidth, img.naturalHeight]") == [176, 110]
            page.get_by_role("button", name="戻って修正").click()
            verify_portrait(confirm_photo(page, PORTRAIT))
            submit_and_return(page, photo_title, with_photo=True)
            remove_published_photo(page, photo_title)
            check_category_filter(page, text_title)
            check_preflight(browser)
        finally:
            browser.close()


if __name__ == "__main__":
    check_consultation_photos()
