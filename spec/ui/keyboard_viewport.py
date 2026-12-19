"""Exercise editable controls with a simulated software keyboard viewport in Chromium."""

import os
import subprocess
from uuid import uuid4

from playwright.sync_api import expect, sync_playwright


ORIGIN = "http://127.0.0.1:3000"
NORMAL_TEAM = "モバイル入力の確認用チーム"
COMPLETED = "動作確認用の完結相談"
SHARE = "動作確認用の共有"
MOCK_VIEWPORT = """
(() => {
  const viewport = new EventTarget();
  let dimensions;
  Object.defineProperties(viewport, {
    height: {get: () => dimensions?.height ?? window.innerHeight},
    width: {get: () => window.innerWidth},
    offsetTop: {get: () => dimensions?.top ?? 0},
    offsetLeft: {get: () => 0},
    pageTop: {get: () => window.scrollY + viewport.offsetTop},
    scale: {get: () => 1}
  });
  Object.defineProperty(window, "visualViewport", {value: viewport});
  window.setKeyboardViewport = (height, top = 0) => {
    dimensions = height ? {height, top} : null;
    viewport.dispatchEvent(new Event("resize"));
    if (top > 0) viewport.dispatchEvent(new Event("scroll"));
  };
})();
"""


def seed_accounts():
    ordinary = f"keyboard-member-{uuid4().hex}@example.test"
    trial = f"keyboard-trial-{uuid4().hex}@example.test"
    password = uuid4().hex
    subprocess.run(
        ["bin/rails", "runner", "-"],
        input="""
abort "Requires RAILS_ENV=test and test mail" unless Rails.env.test? && ActionMailer::Base.delivery_method == :test
Team.transaction do
  account = ->(key) {
    User.create!(display_name: "入力テスター", email: ENV.fetch(key), password: ENV.fetch("BROWSER_PASSWORD"),
                 email_verified_at: Time.current)
  }
  account.call("BROWSER_TRIAL_EMAIL")
  ordinary = account.call("BROWSER_EMAIL")
  team = Team.create!(name: ENV.fetch("BROWSER_TEAM"))
  member = team.memberships.create!(user: ordinary, role: "member", joined_at: Time.current, welcome_seen_at: Time.current)
  Category.find_or_create_by!(name: "設備・備品", team_id: nil)
  Category.find_or_create_by!(name: "お客様対応", team_id: nil)
  { consultation: ENV.fetch("BROWSER_CONSULTATION"), direct_share: ENV.fetch("BROWSER_SHARE") }.each do |origin, title|
    record = team.records.create!(opened_by_membership: member, title: title, origin: origin, status: "completed")
    RecordEntry.publish!(record: record, membership: member, kind: "original",
                         body: (1..40).map { |line| "内容を確認するための記録です #{line}" }.join("\n")) if origin == :consultation
    RecordEntry.publish!(record: record, membership: member, kind: "outcome",
                         body: (1..30).map { |line| "入力確認を行いました #{line}" }.join("\n"))
  end
end
""",
        text=True,
        check=True,
        env=dict(os.environ, BROWSER_EMAIL=ordinary, BROWSER_TRIAL_EMAIL=trial, BROWSER_PASSWORD=password,
                 BROWSER_TEAM=NORMAL_TEAM, BROWSER_CONSULTATION=COMPLETED, BROWSER_SHARE=SHARE),
    )
    return ordinary, trial, password


def sign_in(page, email, password):
    page.goto(ORIGIN + "/session/new")
    page.get_by_label("メールアドレス", exact=True).fill(email)
    page.get_by_label("パスワード", exact=True).fill(password)
    page.get_by_role("button", name="ログイン", exact=True).click()
    expect(page.get_by_role("button", name="ログアウト", exact=True)).to_be_visible()


def visible_between_keyboard(page, locator):
    page.wait_for_function(
        """selector => {
          const input = document.querySelector(selector);
          const bounds = input.getBoundingClientRect();
          return bounds.top >= visualViewport.offsetTop + 2
            && bounds.bottom <= visualViewport.offsetTop + visualViewport.height - 2;
        }""",
        arg=locator,
        timeout=2500,
    )


def frame(page):
    page.evaluate("new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))")


def scroll_to_action(page, action, keyboard_closes=False):
    frame(page)
    action.evaluate("button => button.scrollIntoView({block: 'center', behavior: 'instant'})")
    viewport = page.evaluate("[visualViewport.offsetTop, visualViewport.offsetTop + visualViewport.height]")
    bounds = action.bounding_box()
    if bounds["y"] + bounds["height"] > viewport[1] - 3:
        page.mouse.move(10, viewport[0] + 10)
        page.mouse.wheel(0, 24)
        frame(page)
        for _ in range(3):
            bounds = action.bounding_box()
            remaining = bounds["y"] + bounds["height"] - viewport[1] + 12
            if remaining <= 0:
                break
            page.evaluate("delta => scrollBy({top: delta, behavior: 'instant'})", remaining)
            frame(page)
        bounds = action.bounding_box()
    assert viewport[0] < bounds["y"] and bounds["y"] + bounds["height"] < viewport[1], bounds

    page.mouse.move(bounds["x"] + bounds["width"] / 2, bounds["y"] + bounds["height"] / 2)
    page.mouse.down()
    if keyboard_closes:
        page.evaluate("setKeyboardViewport()")
        frame(page)
    page.mouse.up()


def check_tall_editor(page, field, reference):
    field.evaluate("""(field, reference) => {
      field.style.height = "320px";
      field.setSelectionRange(reference, reference);
    }""", reference)
    field.dispatch_event("input")
    page.wait_for_function(
        r"""() => {
          const field = document.activeElement;
          const bounds = field.getBoundingClientRect();
          const style = getComputedStyle(field);
          const lineHeight = parseFloat(style.lineHeight);
          const line = field.value.slice(0, field.selectionStart).split("\n").length - 1;
          const top = bounds.top + field.clientTop + parseFloat(style.paddingTop) + line * lineHeight - field.scrollTop;
          return bounds.height > visualViewport.height && top >= visualViewport.offsetTop &&
            top + lineHeight <= visualViewport.offsetTop + visualViewport.height;
        }""",
        timeout=2500,
    )
    assert field.evaluate("field => field.selectionStart") == reference
    field.evaluate("field => field.style.removeProperty('height')")


def check_addendum(page, title, comment=False):
    page.get_by_role("link", name=title, exact=True).click()
    page.get_by_text("コメントする" if comment else "自分の経験を追記する", exact=True).click()
    field = page.get_by_label("コメントの本文" if comment else "追記の本文", exact=True)
    selector = "textarea[name='addendum[body]']"
    field.scroll_into_view_if_needed()
    field.focus()
    original_height = page.evaluate("document.scrollingElement.scrollHeight")
    page.evaluate("setKeyboardViewport(240, 50)")
    visible_between_keyboard(page, selector)

    final_line = f"識別用の最終行 {uuid4().hex[:8]}"
    draft = "\n".join([*(f"確認用の文章 {line:02}" for line in range(23)), final_line])
    field.fill(draft)
    field.press("Control+End")
    visible_between_keyboard(page, selector)
    assert field.evaluate("field => field.scrollTop > 0")
    index = draft.index("確認用の文章 10")
    field.evaluate("(field, index) => field.setSelectionRange(index, index)", index)
    page.keyboard.insert_text("途中の修正 ")
    visible_between_keyboard(page, selector)
    draft = draft[:index] + "途中の修正 " + draft[index:]
    assert field.input_value() == draft, "Mid-text editing lost the draft"
    assert field.evaluate("field => field.selectionStart") == index + len("途中の修正 ")
    if page.viewport_size["width"] == 390 and not comment:
        check_tall_editor(page, field, draft.index("確認用の文章 16"))
        field.dispatch_event("input")

    if page.viewport_size["width"] == 320 and not comment:
        summary = page.get_by_text("自分の経験を追記する", exact=True)
        summary.evaluate("summary => summary.parentElement.open = false")
        page.wait_for_function('document.body.style.getPropertyValue("--keyboard-bottom-space") === ""')
        summary.click()
        field.focus()
        visible_between_keyboard(page, selector)
        assert field.input_value() == draft

    page.mouse.move(12, 120)
    page.mouse.wheel(0, -4000)
    page.wait_for_function("window.scrollY < 5")
    frame(page)
    assert page.evaluate("window.scrollY < 5"), "Reading history pulled the page back to the textarea"
    field.dispatch_event("input")
    visible_between_keyboard(page, selector)

    action = page.get_by_role("button", name="コメントを投稿する" if comment else "追記を保存する", exact=True)
    field.fill("　 ")
    scroll_to_action(page, action, keyboard_closes=True)
    expect(page.locator("#addendum-error")).to_be_visible()
    expect(field).to_have_value("　 ")
    field.focus()
    page.evaluate("setKeyboardViewport(185, 80)")
    visible_between_keyboard(page, selector)
    page.evaluate("setKeyboardViewport()")
    frame(page)
    assert page.evaluate("document.scrollingElement.scrollHeight") < original_height + 120

    field.fill(draft)
    page.evaluate("setKeyboardViewport(225, 35)")
    visible_between_keyboard(page, selector)
    saved = []
    page.on("request", lambda request: saved.append(request) if request.method == "POST" and request.url.endswith("/addenda") else None)
    scroll_to_action(page, action)
    expect(page.get_by_role("status").filter(has_text="コメントを投稿しました" if comment else "経験を追記しました")).to_be_visible()
    assert len(saved) == 1
    expect(page.get_by_text(final_line, exact=False)).to_have_count(1)
    page.evaluate("setKeyboardViewport()")
    page.get_by_role("link", name="チームの記録に戻る", exact=False).click()
    expect(page.get_by_role("searchbox", name="キーワード", exact=True)).to_be_visible()


def check_search(page, simulated):
    query = page.get_by_role("searchbox", name="キーワード", exact=True)
    query.focus()
    query.fill("存在しない確認用の記録")
    if simulated:
        page.evaluate("setKeyboardViewport(185, 60)")
        visible_between_keyboard(page, "input[type=search]")
    searches = []
    page.on("request", lambda request: searches.append(request) if "q=" in request.url else None)
    query.dispatch_event("compositionstart", {"data": "存在"})
    query.press("Enter")
    frame(page)
    assert not searches, "Enter during composition submitted the search"
    expect(query).to_be_focused()
    query.dispatch_event("compositionend", {"data": "存在"})
    query.press("Enter")
    expect(page.locator(".record-card")).to_have_count(0)
    expect(query).to_have_value("存在しない確認用の記録")
    assert "q=" in page.url
    page.evaluate("setKeyboardViewport()")


def check_composer_rotation(page):
    page.get_by_role("link", name="みんなに聞く", exact=True).click()
    title = page.get_by_label("一覧の表題", exact=True)
    body = page.get_by_label("相談文", exact=True)
    title.focus()
    page.evaluate("setKeyboardViewport(245, 45)")
    visible_between_keyboard(page, "#consultation_title")
    title.fill("入力の切り替え確認")
    title.press("Tab")
    expect(body).to_be_focused()
    page.keyboard.insert_text("貼り付けた文章です。\n改行した文章です。")
    visible_between_keyboard(page, "#consultation_body")

    page.set_viewport_size({"width": 768, "height": 390})
    page.evaluate("setKeyboardViewport(210, 30)")
    visible_between_keyboard(page, "#consultation_body")
    assert body.input_value() == "貼り付けた文章です。\n改行した文章です。"
    assert title.input_value() == "入力の切り替え確認"
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.evaluate("setKeyboardViewport()")
    page.set_viewport_size({"width": 390, "height": 768})
    page.get_by_role("link", name="チームの記録に戻る", exact=True).click()
    expect(page.get_by_role("searchbox", name="キーワード", exact=True)).to_be_visible()


def check_sample_dialog(page):
    page.goto(ORIGIN + "/account")
    page.locator('button[data-action~="trial-studio#open"]').click()
    dialog = page.get_by_role("dialog", name="お試しスタジオ")
    field = dialog.get_by_role("searchbox", name="投稿例を検索")
    expect(field).to_be_visible()
    field.focus()
    height = page.evaluate("document.scrollingElement.scrollTop")
    page.evaluate("setKeyboardViewport(235, 35)")
    visible_between_keyboard(page, ".trial-window input[type=search]")
    assert field.evaluate("""el => el.getBoundingClientRect().top >=
      el.closest('dialog').querySelector('.trial-bar').getBoundingClientRect().bottom""")
    assert page.evaluate("document.scrollingElement.scrollTop") == height
    field.dispatch_event("compositionstart", {"data": "リング"})
    field.evaluate("""field => {
      field.value = "リング";
      field.dispatchEvent(new InputEvent("input", {bubbles: true, isComposing: true}));
    }""")
    expect(dialog.locator(".trial-card:visible")).to_have_count(8)
    field.press("Enter")
    expect(field).to_be_focused()
    field.dispatch_event("compositionend", {"data": "リング"})
    expect(dialog.locator(".trial-card:visible")).to_have_count(2)
    dialog.locator('button[data-action~="trial-studio#close"]').click()
    expect(dialog).to_be_hidden()
    page.evaluate("setKeyboardViewport()")


def open_trial(page):
    page.get_by_role("button", name="まずは体験してみる", exact=True).click()
    expect(page.get_by_role("heading", name="体験チームへようこそ！", exact=True)).to_be_visible()


def check_practice(page):
    rings = page.locator(".record-card").filter(
        has=page.get_by_role("link", name="棚のリング、8個のうち7個使える？", exact=True)
    )
    rings.get_by_text("「整う」の例を見る", exact=True).click()
    rings.get_by_role("link", name="相談を完結してみる", exact=True).click()
    expect(page.get_by_role("heading", name="練習用の相談", exact=True)).to_be_visible()
    outcome = page.get_by_label("対応結果", exact=True)
    outcome.focus()
    page.evaluate("setKeyboardViewport(245, 55)")
    visible_between_keyboard(page, "#outcome_body")
    outcome.fill("姿勢を確認し、腰の位置が変わりました。\n次回も使う内容を記録します。")
    expect(page.get_by_role("button", name="入力例を使う", exact=True)).to_be_disabled()
    scroll_to_action(page, page.get_by_role("button", name="結果を記録して完結する", exact=True))
    expect(page.get_by_role("heading", name="相談がチームの知識になりました！", exact=True)).to_be_visible()


if __name__ == "__main__":
    ordinary, trial, password = seed_accounts()
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            for width in (320, 390, 430, 1200):
                emulated = width < 500
                page = browser.new_page(viewport={"width": width, "height": 768},
                                        is_mobile=emulated, has_touch=emulated)
                page.add_init_script(MOCK_VIEWPORT)
                sign_in(page, ordinary, password)
                page.get_by_role("link", name=NORMAL_TEAM, exact=True).click()
                if emulated:
                    check_addendum(page, COMPLETED)
                    check_addendum(page, SHARE, comment=True)
                if width == 390:
                    check_composer_rotation(page)
                check_search(page, emulated)
                if width == 390:
                    check_sample_dialog(page)
                page.close()
                print(f"Keyboard checks at {width}px passed", flush=True)

            page = browser.new_page(viewport={"width": 390, "height": 768}, is_mobile=True, has_touch=True)
            page.add_init_script(MOCK_VIEWPORT)
            sign_in(page, trial, password)
            open_trial(page)
            trial_url = page.url
            check_practice(page)
            page.goto(trial_url)
            check_addendum(page, "棚のリング、8個のうち7個使える？")
            check_addendum(page, "入り口に飾ってる観葉植物が好評です🌿", comment=True)
            check_search(page, simulated=True)
            print("Private trial keyboard checks passed", flush=True)
        finally:
            browser.close()
