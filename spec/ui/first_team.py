"""Check first-team choices, team creation, and a second person's invitation."""

import os
import re
import subprocess
from uuid import uuid4

from playwright.sync_api import expect, sync_playwright

from personal_invitations import ORIGIN, sign_in, submit_native_form

MOBILE_VIEWPORTS = ((320, 568), (360, 640), (375, 640), (390, 664), (390, 844), (430, 740), (440, 812))
CHOICE_HEADINGS = ["ひとりで試してみたい", "仲間と一緒に始めたい", "チームに招待されている"]
CHOICE_ACTIONS = ["まずは体験してみる", "新しくチームを作る", "既存のチームに参加する"]
TRIAL_COPY = ["仲間のやりとりを、AIがまとめる。", "あなたの一言が、次の人の答えに。"]


def seed_accounts():
    host = f"first-team-host-{uuid4().hex}@example.test"
    guest = f"first-team-guest-{uuid4().hex}@example.test"
    password = uuid4().hex
    subprocess.run(
        ["bin/rails", "runner", "-"],
        input="""
abort "Requires RAILS_ENV=test and test mail" unless Rails.env.test? && ActionMailer::Base.delivery_method == :test
User.transaction do
  [["HOST_EMAIL", "ユウキ"], ["GUEST_EMAIL", "ミナ"]].each do |key, name|
    User.create!(display_name: name, email: ENV.fetch(key), password: ENV.fetch("TEST_PASSWORD"),
                 email_verified_at: Time.current)
  end
end
""",
        env=dict(os.environ, HOST_EMAIL=host, GUEST_EMAIL=guest, TEST_PASSWORD=password),
        text=True,
        check=True,
    )
    return host, guest, password


def assert_choice_layout(page, wide=False):
    cards = page.locator(".first-team-option")
    expect(cards).to_have_count(3)
    expect(cards.get_by_role("heading", level=3)).to_have_text(CHOICE_HEADINGS)
    expect(cards.locator(".studio-action")).to_have_text(CHOICE_ACTIONS)
    expect(cards.locator("img")).to_have_count(3)
    illustrations = page.locator(".first-team .invite-hero img, .first-team-option img")
    expect(illustrations).to_have_count(4)
    for image in illustrations.all():
        expect(image).to_be_visible()
        assert image.evaluate("img => img.decode().then(() => img.naturalWidth > 0)")
    lines = first_trial_card(page).locator(".first-team-copy p span")
    expect(lines).to_have_text(TRIAL_COPY)
    positions = [cards.nth(index).bounding_box() for index in range(3)]
    if wide:
        assert positions[0]["x"] < positions[1]["x"] < positions[2]["x"]
        assert max(box["y"] for box in positions) - min(box["y"] for box in positions) <= 2
        assert max(box["width"] for box in positions) - min(box["width"] for box in positions) <= 2
    else:
        assert max(box["x"] for box in positions) - min(box["x"] for box in positions) <= 2
        assert positions[0]["y"] < positions[1]["y"] < positions[2]["y"]
    for card, position in zip(cards.all(), positions):
        expect(card.locator("a, button")).to_have_count(1)
        action = card.locator("a, button").bounding_box()
        image = card.locator("img").bounding_box()
        assert action["width"] >= position["width"] - 34
        assert action["height"] >= 44
        if not wide:
            assert image["x"] < card.get_by_role("heading").bounding_box()["x"]
    assert page.evaluate("getComputedStyle(document.querySelector('.studio-header'), '::before').content === 'none'")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")


def first_trial_card(page):
    return page.locator(".first-team-option").filter(
        has=page.get_by_role("heading", name="ひとりで試してみたい", level=3, exact=True)
    )


def check_requested_viewports(page):
    previous_size = page.viewport_size
    copy = first_trial_card(page).locator(".first-team-copy p span")
    actions = page.locator(".first-team-option .studio-action")
    for width, height in (*MOBILE_VIEWPORTS, (1366, 900)):
        page.set_viewport_size({"width": width, "height": height})
        page.evaluate("window.scrollTo(0, 0)")
        assert_choice_layout(page, wide=width == 1366)
        for action in actions.all():
            expect(action, f"{width}x{height}: {action.inner_text()} must fit the first viewport").to_be_in_viewport(ratio=1)
        for line in copy.all():
            assert line.evaluate("el => el.offsetHeight <= parseFloat(getComputedStyle(el).lineHeight) + 1"), (width, height)
        assert copy.first.bounding_box()["y"] < copy.last.bounding_box()["y"]

    page.set_viewport_size({"width": 320, "height": 568})
    root = page.locator("html")
    original_size = root.evaluate("root => parseFloat(getComputedStyle(root).fontSize)")
    root.evaluate("root => { root.style.fontSize = '200%'; }")
    assert root.evaluate("root => parseFloat(getComputedStyle(root).fontSize)") == 2 * original_size
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    for action in actions.all():
        action.focus()
        expect(action).to_be_in_viewport(ratio=1)
        assert action.bounding_box()["height"] >= 44
    root.evaluate("root => root.style.removeProperty('font-size')")
    page.set_viewport_size(previous_size)
    page.evaluate("window.scrollTo(0, 0)")


def check_choices(page, wide=False):
    expect(page.get_by_role("heading", name="ナレハブへようこそ！")).to_be_visible()
    expect(page.get_by_role("heading", name="どの方法で始めますか？")).to_be_visible()
    create = page.get_by_role("link", name="新しくチームを作る", exact=True)
    join = page.get_by_role("link", name="既存のチームに参加する", exact=True)
    assert_choice_layout(page, wide)

    trial = page.get_by_role("button", name="まずは体験してみる", exact=True)
    trial.focus()
    expect(trial).to_be_focused()
    trial.press("Tab")
    expect(create).to_be_focused()
    create.press("Tab")
    expect(join).to_be_focused()

    create.focus()
    expect(create).to_be_focused()
    create.press("Enter")
    expect(page.get_by_role("heading", name="新しくチームを作る")).to_be_visible()
    expect(page.get_by_text("作成すると、あなたが最初の代表者になります。", exact=False)).to_be_visible()
    field = page.get_by_label("チーム名", exact=True)
    field.fill("　 ")
    page.get_by_role("button", name="チームを作る", exact=True).click()
    expect(page.get_by_role("alert")).to_contain_text("チーム名を入力してください。")
    expect(field).to_have_value("　 ")
    page.get_by_role("link", name="選択画面に戻る", exact=True).click()
    join.click()
    expect(page.get_by_role("heading", name="チームへの参加待ち")).to_be_visible()
    expect(page.locator(".invite-hero img")).to_be_visible()
    expect(page.locator(".first-team-option")).to_have_count(0)
    expect(page.get_by_role("button", name="IDをコピー", exact=True)).to_be_visible()
    page.get_by_role("link", name="選択画面に戻る", exact=True).click()
    expect(create).to_be_visible()


def finish_welcome(page):
    page.get_by_role("button", name="チームの記録を見る", exact=True).click()
    expect(page).to_have_url(re.compile(r"/teams/\d+/records$"))
    expect(page.get_by_role("searchbox", name="キーワード", exact=True)).to_be_visible()
    return page.url


def check_readonly_invitation_copy(page):
    page.get_by_text("招待リンクを発行・管理する", exact=True).click()
    page.get_by_role("button", name="招待リンクを発行する", exact=True).click()
    field = page.locator("#invitation-url")
    expect(field).to_be_visible()
    assert field.evaluate("field => field.readOnly && field.value.length > 0")
    page.evaluate("""() => {
      const field = document.querySelector("#invitation-url");
      window.invitationWasCopied = false;
      Object.defineProperty(navigator.clipboard, "writeText", {
        configurable: true,
        value: async value => { window.invitationWasCopied = value === field.value; }
      });
    }""")
    copy = page.get_by_role("button", name="リンクをコピー", exact=True)
    copy.click()
    expect(page.get_by_role("status").filter(has_text="リンクをコピーしました。")).to_be_visible()
    assert page.evaluate("window.invitationWasCopied")
    page.evaluate("""() => Object.defineProperty(navigator.clipboard, "writeText", {
      configurable: true, value: async () => { throw new Error("Clipboard unavailable"); }
    })""")
    copy.click()
    expect(page.get_by_role("status").filter(has_text="選択したリンクを手動でコピー")).to_be_visible()
    expect(field).to_be_focused()
    assert field.evaluate("field => field.selectionStart === 0 && field.selectionEnd === field.value.length")


def check_creation_and_invitation(browser, host_email, guest_email, password):
    with browser.new_context(viewport={"width": 320, "height": 750}) as host_context, \
         browser.new_context(viewport={"width": 390, "height": 844}) as guest_context:
        host, guest = host_context.new_page(), guest_context.new_page()
        sign_in(host, host_email, password)
        check_requested_viewports(host)
        check_choices(host)
        host.set_viewport_size({"width": 1366, "height": 900})
        check_choices(host, wide=True)
        host.set_viewport_size({"width": 320, "height": 750})

        sign_in(guest, guest_email, password)
        check_choices(guest)
        guest.set_viewport_size({"width": 430, "height": 844})
        assert_choice_layout(guest)
        guest.set_viewport_size({"width": 390, "height": 844})
        guest.get_by_role("link", name="既存のチームに参加する", exact=True).click()
        code = guest.locator("[data-invitation-recipient-target=code]").inner_text().strip()

        team = "ピラティス仲間のはじめてのチーム" * 6
        host.get_by_role("link", name="新しくチームを作る", exact=True).click()
        host.get_by_label("チーム名", exact=True).fill(f"　{team}　")
        host.get_by_role("button", name="チームを作る", exact=True).click()
        expect(host.get_by_role("heading", name="ようこそ！")).to_be_visible()
        expect(host.get_by_text(f"{team}を作成しました。", exact=True)).to_be_visible()
        expect(host.get_by_text("あなたが代表者です。", exact=True)).to_be_visible()
        expect(host.get_by_role("link", name="仲間を招待する", exact=True)).to_be_visible()
        assert host.evaluate("document.documentElement.scrollWidth <= innerWidth")
        records_url = finish_welcome(host)

        host.goto(ORIGIN + "/account")
        host.get_by_role("link", name="仲間を招待する", exact=True).click()
        host.get_by_label("招待用ID", exact=True).fill(code)
        submit_native_form(host, "招待相手を確認する")
        expect(host.get_by_role("heading", name="招待内容の確認")).to_be_visible()
        host.get_by_role("button", name="ミナさんを招待する", exact=True).click()
        expect(host.get_by_role("heading", name="招待した仲間の参加待ち")).to_be_visible()

        guest.bring_to_front()
        expect(guest.get_by_role("heading", name="招待が届きました")).to_be_visible(timeout=35000)
        expect(guest.locator(".first-team-option")).to_have_count(0)
        guest.get_by_role("button", name="このチームに参加する", exact=True).click()
        expect(guest.get_by_text(f"{team} に参加しました。", exact=True)).to_be_visible()
        assert finish_welcome(guest) == records_url
        guest.goto(ORIGIN + "/account")
        expect(guest.get_by_role("link", name=team, exact=True)).to_be_visible()
        expect(guest.locator(".first-team-option")).to_have_count(0)
        expect(guest.get_by_role("link", name="仲間を招待する", exact=True)).to_have_count(0)
        check_readonly_invitation_copy(host)


if __name__ == "__main__":
    host, guest, password = seed_accounts()
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            check_creation_and_invitation(browser, host, guest, password)
        finally:
            browser.close()
