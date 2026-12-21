"""Exercise the cross-device, two-account invitation flow using only the Rails CI server."""

import os
import re
import subprocess
from urllib.parse import parse_qs, urlsplit
from uuid import uuid4

from playwright.sync_api import expect, sync_playwright

ORIGIN = "http://127.0.0.1:3000"
TEAM = "招待の動作確認スタジオ"
MOBILE_UA = ("Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 "
             "(KHTML, like Gecko) Chrome/136.0.0.0 Mobile Safari/537.36")
IPAD_UA = ("Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 "
           "(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1")


def seed_accounts():
    guest = f"guest-{uuid4().hex}@example.test"
    host = f"host-{uuid4().hex}@example.test"
    password = uuid4().hex
    subprocess.run(
        ["bin/rails", "runner", "-"],
        input="""
abort "Requires RAILS_ENV=test and test mail" unless Rails.env.test? && ActionMailer::Base.delivery_method == :test
Team.transaction do
  team = Team.create!(name: ENV.fetch("INVITE_TEAM"))
  account = lambda do |key, name|
    User.create!(display_name: name, email: ENV.fetch(key), password: ENV.fetch("TEST_PASSWORD"),
                 email_verified_at: Time.current)
  end
  account.call("GUEST_EMAIL", "ミナ")
  team.memberships.create!(user: account.call("HOST_EMAIL", "ユウキ"), role: "representative",
                           joined_at: Time.current, welcome_seen_at: Time.current)
end
""",
        env=dict(os.environ, INVITE_TEAM=TEAM, GUEST_EMAIL=guest, HOST_EMAIL=host, TEST_PASSWORD=password),
        text=True,
        check=True,
    )
    return guest, host, password


def sign_in(page, email, password):
    page.goto(ORIGIN + "/session/new")
    page.get_by_label("メールアドレス", exact=True).fill(email)
    page.get_by_label("パスワード", exact=True).fill(password)
    page.get_by_role("button", name="ログイン", exact=True).click()
    expect(page).to_have_url(ORIGIN + "/account")


def share_text(page, code):
    line = page.get_by_role("button", name="LINEで送る", exact=True)
    expect(line).to_be_visible()
    expect(line).to_be_enabled()
    expect(page.get_by_text("LINEに表示名・招待用ID・有効期限を渡します。", exact=False)).to_be_visible()
    expect(page.get_by_text("このボタンからLINEで送れるのは", exact=False)).to_be_hidden()
    # No navigation or outgoing request to LINE. Check only the proposed share text.
    with page.expect_response(lambda response: response.url.startswith("https://line.me/R/share?")) as share:
        line.click()
    assert share.value.status == 204
    text = parse_qs(urlsplit(share.value.url).query)["text"][0]
    assert "ミナ" in text and code in text and "24時間" in text and "@example.test" not in text
    return text


def submit_native_form(page, label):
    # Rails disables CSRF checks in this test environment. Verify the browser's actual Origin.
    with page.expect_request(lambda req: req.method == "POST" and req.is_navigation_request()) as submitted:
        page.get_by_role("button", name=label, exact=True).click()
    assert submitted.value.header_value("origin") == ORIGIN


def check_qr(page):
    # Load the account response policy directly, as when refreshing after login.
    page.reload()
    submit_native_form(page, "QRコードを表示する")
    canvas = page.locator("canvas[data-invitation-qr-target=image]")
    expect(canvas).to_be_visible()
    # Decode the rendered pixels with the same self-hosted fallback as the camera reader.
    page.wait_for_function("""() => {
      const image = document.querySelector('canvas[data-invitation-qr-target=image]')
      return image && image.width > 0 && image.width === image.height && !image.hidden
    }""")
    assert canvas.evaluate("""async image => {
      await import("jsqr")
      const {width, height} = image
      const pixels = image.getContext("2d").getImageData(0, 0, width, height)
      const payload = window.jsQR(pixels.data, width, height)?.data || ""
      const prefix = location.origin + "/account#invite="
      return payload.startsWith(prefix) && /^KHQ-[a-f0-9]{32}$/.test(payload.slice(prefix.length))
    }""")
    page.get_by_role("link", name="招待用IDに戻る").click()


def send_invitation(page, text, code):
    page.get_by_role("link", name="仲間を招待する", exact=True).click()
    expect(page.get_by_role("button", name="QRコードを読み取る")).to_be_visible()
    expect(page.get_by_role("button", name="貼り付け", exact=True)).to_be_visible()
    field = page.get_by_label("招待用ID", exact=True)
    # A denied clipboard read must never leave a previous recipient in the field.
    page.evaluate("""() => Object.defineProperty(navigator.clipboard, "readText", {
      configurable: true, value: async () => { throw new Error("Denied") }
    })""")
    field.fill("KH-ABCD-EFGH-JKLM")
    page.get_by_role("button", name="貼り付け", exact=True).click()
    expect(field).to_have_value("")
    expect(page.get_by_text("入力欄に直接、招待用IDを貼り付けてください。")).to_be_visible()
    # Simulate pasting a whole message without touching the system clipboard.
    field.evaluate("""(input, text) => {
      const clipboardData = new DataTransfer()
      clipboardData.setData("text/plain", text)
      input.dispatchEvent(new ClipboardEvent("paste", {clipboardData, bubbles: true, cancelable: true}))
    }""", text)
    expect(field).to_have_value(code)
    submit_native_form(page, "招待相手を確認する")
    expect(page.get_by_role("heading", name="招待内容の確認")).to_be_visible()
    expect(page.get_by_role("main")).to_contain_text(TEAM)
    assert code not in page.url
    page.get_by_role("button", name="ミナさんを招待する", exact=True).click()
    expect(page.get_by_role("heading", name="招待した仲間の参加待ち")).to_be_visible()


def check_large_screens(browser, email, password, code):
    devices = [
        {"viewport": {"width": 1366, "height": 900}},
        {"viewport": {"width": 820, "height": 1180}, "user_agent": IPAD_UA, "has_touch": True},
    ]
    for device in devices:
        context = browser.new_context(**device, service_workers="block")
        external = []

        def only_rails(route):
            if route.request.url.startswith(ORIGIN + "/"):
                return route.continue_()
            external.append(urlsplit(route.request.url).hostname)
            route.fulfill(status=204)

        try:
            context.route("**/*", only_rails)
            page = context.new_page()
            sign_in(page, email, password)
            page.get_by_role("link", name="既存のチームに参加する").click()
            expect(page.locator("[data-invitation-recipient-target=code]")).to_have_text(code)
            copy = page.get_by_role("button", name="IDをコピー", exact=True)
            line = page.get_by_role("button", name="LINEで送る", exact=True)
            expect(copy).to_be_visible()
            expect(line).to_be_visible()
            expect(line).to_be_disabled()
            expect(line).to_have_accessible_description(re.compile("スマートフォンのみ.*IDをコピー"))
            expect(page.get_by_text("このボタンからLINEで送れるのは", exact=False)).to_be_visible()
            expect(page.get_by_text("LINEに表示名・招待用ID・有効期限を渡します。", exact=False)).to_be_hidden()
            left, right = copy.bounding_box(), line.bounding_box()
            assert left["x"] < right["x"] and abs(left["y"] - right["y"]) < 2
            expect(page.get_by_role("button", name="QRコードを表示する")).to_be_enabled()
            # Exercise ID copy without touching the system clipboard or opening LINE.
            page.evaluate("""() => Object.defineProperty(navigator.clipboard, "writeText", {
              configurable: true, value: async value => { window.copied = value }
            })""")
            copy.click()
            expect(page.get_by_text("招待用IDをコピーしました。", exact=False)).to_be_visible()
            assert page.evaluate("window.copied") == code
            expect(page).to_have_url(ORIGIN + "/account?code=1")
            assert not external
        finally:
            context.close()


def check_personal_invitations(browser):
    guest_email, host_email, password = seed_accounts()
    contexts = [browser.new_context(viewport={"width": 390, "height": 844},
                                    user_agent=MOBILE_UA, service_workers="block") for _ in range(2)]
    try:
        for context in contexts:
            context.route("**/*", lambda route: route.continue_() if route.request.url.startswith(ORIGIN + "/")
                          else route.fulfill(status=204))
        guest, host = [context.new_page() for context in contexts]
        sign_in(guest, guest_email, password)
        guest.get_by_role("link", name="既存のチームに参加する").click()
        expect(guest.get_by_role("heading", name="チームへの参加待ち")).to_be_visible()
        code = guest.locator("[data-invitation-recipient-target=code]").inner_text().strip()
        assert re.fullmatch(r"KH(?:-[A-Z2-9]{4}){3}", code)
        text = share_text(guest, code)
        check_qr(guest)
        expect(guest.get_by_role("button", name="IDをコピー")).to_be_visible()

        check_large_screens(browser, guest_email, password, code)
        sign_in(host, host_email, password)
        send_invitation(host, text, code)
        guest.bring_to_front()
        # Stay on the account page. No email, invitation URL or manual reload.
        expect(guest.get_by_role("heading", name="招待が届きました")).to_be_visible(timeout=35000)
        expect(guest.get_by_role("main")).to_contain_text(TEAM)
        expect(guest.get_by_role("main")).to_contain_text("ユウキ")
        guest.get_by_role("button", name="このチームに参加する").click()
        expect(guest.get_by_role("heading", name="ようこそ！")).to_be_visible()
        expect(guest.get_by_role("main")).to_contain_text(TEAM)
    finally:
        for context in contexts:
            context.close()


if __name__ == "__main__":
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            check_personal_invitations(browser)
        finally:
            browser.close()
