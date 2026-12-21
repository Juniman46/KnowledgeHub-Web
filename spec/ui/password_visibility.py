"""Exercise mobile account forms, password fields, and public information links."""

from io import BytesIO
import json
import os
import re
import subprocess
from uuid import uuid4

from PIL import Image
from playwright.sync_api import expect, sync_playwright

from personal_invitations import check_personal_invitations

BASE_URL = "http://127.0.0.1:3000"


def account_links(email):
    # Use the application's token issuer with the disposable CI database.
    result = subprocess.run(
        ["bin/rails", "runner", "-"],
        input="""
abort "This check requires RAILS_ENV=test" unless Rails.env.test?
user = User.find_by!(email: ENV.fetch("BROWSER_EMAIL"))
routes = Rails.application.routes.url_helpers
puts JSON.generate(
  confirmation: routes.email_confirmation_path(token: user.confirmation_delivery.last),
  reset: routes.edit_password_reset_path(token: User.password_reset_delivery(user.email).last)
)
""",
        env=dict(os.environ, BROWSER_EMAIL=email),
        text=True,
        stdout=subprocess.PIPE,
        check=True,
    )
    return json.loads(result.stdout.strip().splitlines()[-1])


def check_new_password_hint(page, label):
    field = page.get_by_label(label, exact=True)
    expect(field).to_have_attribute("minlength", "15")
    expect(field).to_have_accessible_description(re.compile(r"15文字以上.*必須ではありません.*自動生成", re.S))


def check_toggle(page, label, value, autocomplete, other_field=None):
    field = page.get_by_label(label, exact=True)
    name = field.get_attribute("name")
    show = page.get_by_role("button", name=f"{label}を表示", exact=True)
    hide = page.get_by_role("button", name=f"{label}を隠す", exact=True)
    expect(field).to_have_attribute("type", "password")
    expect(field).to_have_attribute("autocomplete", autocomplete)
    expect(show).to_have_attribute("type", "button")
    expect(show).to_have_attribute("aria-controls", field.get_attribute("id"))
    expect(show).to_have_text("表示")
    field_box = field.bounding_box()
    button_box = show.bounding_box()
    assert field_box["x"] + field_box["width"] <= button_box["x"]
    assert button_box["y"] == field_box["y"]
    assert button_box["x"] + button_box["width"] <= page.viewport_size["width"]

    field.fill(value)
    field.press("Tab")
    expect(show).to_be_focused()
    show.press("Enter")
    expect(field).to_have_attribute("type", "text")
    expect(field).to_have_value(value)
    expect(field).to_have_attribute("autocomplete", autocomplete)
    expect(hide).to_have_text("隠す")
    if other_field is not None:
        expect(other_field).to_have_attribute("type", "password")
        expect(other_field).to_have_value(value)

    hide.press("Space")
    expect(show).to_be_visible()
    expect(field).to_have_attribute("type", "password")
    expect(field).to_have_value(value)
    expect(field).to_have_attribute("name", name)


def check_public_information(page, origin):
    for document in ("利用規約", "プライバシーポリシー"):
        link = page.get_by_role("link", name=document, exact=True)
        link.focus()
        link.press("Enter")
        expect(page.get_by_role("heading", name=document, exact=True, level=1)).to_be_visible()
        assert page.evaluate("document.documentElement.scrollWidth <= window.innerWidth"), document
        page.get_by_role("link", name=f"{origin}に戻る", exact=True).click()
        expect(page.get_by_role("heading", name=origin, exact=True, level=1)).to_be_visible()


def check_brand_icons(page):
    mark = page.locator(".studio-logo img")
    mark.evaluate("img => img.decode()")
    favicon = page.locator('link[rel="icon"][type="image/svg+xml"]')
    expect(favicon).to_have_attribute("href", mark.get_attribute("src"))
    for selector, size in (('link[rel="icon"][type="image/png"]', 512), ('link[rel="apple-touch-icon"]', 180)):
        href = page.locator(selector).get_attribute("href")
        response = page.request.get(BASE_URL + href)
        assert response.ok
        with Image.open(BytesIO(response.body())) as image:
            assert image.format == "PNG" and image.size == (size, size)
            image.verify()


def check_account_forms(page):
    email = f"visibility-{uuid4().hex}@example.test"
    password = uuid4().hex
    new_password = uuid4().hex

    page.goto(BASE_URL)
    brand = page.get_by_role("heading", name="ナレハブ", exact=True)
    expect(brand).to_be_visible()
    trademark = page.locator(".home-trademark")
    expect(trademark).to_have_text("™\ufe0e")
    expect(trademark).to_have_attribute("aria-hidden", "true")
    check_brand_icons(page)
    hero = page.get_by_role("img", name="ピラティスのリフォーマーの写真を囲む、チームの会話")
    hero.evaluate("img => img.decode()")
    for width in (320, 390, 1024):
        page.set_viewport_size({"width": width, "height": 844})
        assert page.evaluate("document.documentElement.scrollWidth <= window.innerWidth"), width
        expect(trademark).to_be_visible()
        logo = brand.bounding_box()
        tm = trademark.bounding_box()
        banner = hero.bounding_box()
        gap = tm["x"] - (logo["x"] + logo["width"])
        assert 0 <= gap < tm["width"], width
        assert logo["y"] <= tm["y"] < logo["y"] + logo["height"] / 2, width
        assert tm["x"] + tm["width"] <= banner["x"] + banner["width"], width
        expect(page.get_by_role("link", name="ログイン", exact=True)).to_be_visible()
    page.set_viewport_size({"width": 390, "height": 844})
    page.get_by_role("link", name="アカウントを作成", exact=True).click()
    expect(trademark).to_have_count(0)
    check_public_information(page, "新規登録")
    check_new_password_hint(page, "パスワード")
    page.get_by_label("表示名", exact=True).fill("架空の利用者")
    page.get_by_label("メールアドレス", exact=True).fill(email)
    check_toggle(page, "パスワード", password, "new-password")
    page.get_by_role("button", name="新規登録", exact=True).click()
    expect(page.get_by_role("heading", name="確認メールのご案内")).to_be_visible()

    links = account_links(email)
    page.goto(BASE_URL + links["confirmation"])
    expect(page.get_by_role("heading", name="ログイン")).to_be_visible()
    check_public_information(page, "ログイン")
    page.goto(BASE_URL + links["reset"])
    check_new_password_hint(page, "新しいパスワード")
    new_field = page.get_by_label("新しいパスワード", exact=True)
    confirmation = page.get_by_label("新しいパスワード（確認）", exact=True)
    confirmation.fill(new_password)
    check_toggle(page, "新しいパスワード", new_password, "new-password", other_field=confirmation)
    check_toggle(page, "新しいパスワード（確認）", new_password, "new-password", other_field=new_field)
    page.get_by_role("button", name="新しいパスワード（確認）を表示", exact=True).click()
    page.get_by_role("button", name="新しいパスワードを設定する", exact=True).click()

    expect(page.get_by_role("heading", name="ログイン")).to_be_visible()
    page.get_by_label("メールアドレス", exact=True).fill(email)
    check_toggle(page, "パスワード", new_password, "current-password")
    page.get_by_role("button", name="ログイン", exact=True).click()
    expect(page.get_by_role("heading", name="ナレハブへようこそ！")).to_be_visible()
    page.get_by_role("link", name="既存のチームに参加する").click()
    expect(page.get_by_role("heading", name="チームへの参加待ち")).to_be_visible()


if __name__ == "__main__":
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            check_account_forms(browser.new_page(viewport={"width": 390, "height": 844}))
            check_personal_invitations(browser)
        finally:
            browser.close()
