"""Exercise editable controls with a simulated software keyboard viewport in Chromium."""

import os
import re
import subprocess
from uuid import uuid4

from playwright.sync_api import expect, sync_playwright


ORIGIN = "http://127.0.0.1:3000"
NORMAL_TEAM = "モバイル入力の確認用チーム"
COMPLETED = "動作確認用の完結相談"
SHARE = "動作確認用の共有"
OPEN = "動作確認用の返信がある相談"
REPLY_TARGET = "動作確認用の返信先"
PRACTICE_EXAMPLE = "ミナさんに教わった「最初と今で、腰の感覚はどう違う？」という声かけを試したら、お客様自身が腰の変化に気づいてくれました。"
MOCK_VIEWPORT = """
(() => {
  const viewport = new EventTarget();
  let dimensions;
  Object.defineProperties(viewport, {
    height: {get: () => dimensions?.height ?? window.innerHeight},
    width: {get: () => window.innerWidth / viewport.scale},
    offsetTop: {get: () => dimensions?.top ?? 0},
    offsetLeft: {get: () => 0},
    pageTop: {get: () => window.scrollY + viewport.offsetTop},
    scale: {get: () => dimensions?.scale ?? 1}
  });
  Object.defineProperty(window, "visualViewport", {value: viewport});
  window.setKeyboardViewport = (height, top = 0, scale = 1) => {
    dimensions = height ? {height, top, scale} : null;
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
  category = Category.find_or_create_by!(name: "設備・備品", team_id: nil)
  Category.find_or_create_by!(name: "お客様対応", team_id: nil)
  peer = User.create!(display_name: "入力テスターの同僚", email: ordinary.email.sub("@", "-peer@"),
                      password: ENV.fetch("BROWSER_PASSWORD"), email_verified_at: Time.current)
  colleague = team.memberships.create!(user: peer, role: "member", joined_at: Time.current,
                                       welcome_seen_at: Time.current)
  open = ConsultationForm.new(category_id: category.id, title: ENV.fetch("BROWSER_OPEN"),
                              body: "点検時の対応手順を確認します。", submission_key: SecureRandom.uuid).save!(member)
  RecordEntry.publish!(record: open, membership: colleague, kind: "reply", body: "受付のチェック表を参照してください。")
  ConsultationForm.new(category_id: category.id, title: ENV.fetch("BROWSER_REPLY_TARGET"),
                       body: "点検箇所について教えてください。", submission_key: SecureRandom.uuid).save!(colleague)
  { consultation: ENV.fetch("BROWSER_CONSULTATION"), direct_share: ENV.fetch("BROWSER_SHARE") }.each do |origin, title|
    record = team.records.create!(opened_by_membership: member, title: title, origin: origin, status: "completed")
    RecordEntry.publish!(record: record, membership: member, kind: "original",
                         body: (1..40).map { |line| "内容を確認するための記録です #{line}" }.join("\n")) if origin == :consultation
    RecordEntry.publish!(record: record, membership: member, kind: "outcome",
                         body: (1..30).map { |line| "入力確認を行いました #{line}" }.join("\n"))
    RecordEntry.publish!(record: record, membership: colleague, kind: "addendum",
                         body: "先に書かれた短いコメントです。") if origin == :direct_share
  end
end
""",
        text=True,
        check=True,
        env=dict(os.environ, BROWSER_EMAIL=ordinary, BROWSER_TRIAL_EMAIL=trial, BROWSER_PASSWORD=password,
                 BROWSER_TEAM=NORMAL_TEAM, BROWSER_CONSULTATION=COMPLETED, BROWSER_SHARE=SHARE,
                 BROWSER_OPEN=OPEN, BROWSER_REPLY_TARGET=REPLY_TARGET),
    )
    return ordinary, trial, password


def sign_in(page, email, password, check_keyboard=False):
    page.goto(ORIGIN + "/session/new")
    page.get_by_label("メールアドレス", exact=True).fill(email)
    password_input = page.get_by_label("パスワード", exact=True)
    password_input.fill(password)
    if check_keyboard:
        page.evaluate("setKeyboardViewport(210, 45)")
        visible_between_keyboard(page, "#password")
        for action, input_type in (("表示", "text"), ("隠す", "password")):
            toggle = page.get_by_role("button", name=f"パスワードを{action}", exact=True)
            scroll_to_action(page, toggle)
            expect(password_input).to_have_attribute("type", input_type)
            assert password_input.input_value() == password, "Password value changed during the visibility toggle"
            password_input.focus()
            visible_between_keyboard(page, "#password")
        page.evaluate("setKeyboardViewport()")
    page.get_by_role("button", name="ログイン", exact=True).click()
    expect(page.get_by_role("button", name="ログアウト", exact=True)).to_be_visible()


def visible_between_keyboard(page, locator):
    page.wait_for_function(
        """selector => {
          const input = document.querySelector(selector);
          if (!input) return false;
          const bounds = input.getBoundingClientRect();
          return bounds.top >= visualViewport.offsetTop + 2
            && bounds.bottom <= visualViewport.offsetTop + visualViewport.height - 2;
        }""",
        arg=locator,
        timeout=2500,
    )


def frame(page):
    page.evaluate("new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))")


def scroll_to_action(page, action, keyboard_closes=False, align=True):
    frame(page)
    if align:
        action.evaluate("button => button.scrollIntoView({block: 'center', behavior: 'instant'})")
    viewport = page.evaluate("[visualViewport.offsetTop, visualViewport.offsetTop + visualViewport.height]")
    bounds = action.bounding_box()
    if align and bounds["y"] + bounds["height"] > viewport[1] - 3:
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
        assert abs(action.bounding_box()["y"] - bounds["y"]) <= 1, "Keyboard dismissal moved the pressed control"
    page.mouse.up()


def visible_caret(page):
    page.wait_for_function(
        r"""() => {
          const field = document.activeElement;
          const bounds = field.getBoundingClientRect();
          const style = getComputedStyle(field);
          const lineHeight = parseFloat(style.lineHeight);
          const line = field.value.slice(0, field.selectionStart).split("\n").length - 1;
          const top = bounds.top + field.clientTop + parseFloat(style.paddingTop) + line * lineHeight - field.scrollTop;
          return top >= visualViewport.offsetTop &&
            top + lineHeight <= visualViewport.offsetTop + visualViewport.height;
        }""",
        timeout=2500,
    )


def check_tall_editor(page, field, reference):
    field.evaluate("""(field, reference) => {
      field.style.height = "320px";
      field.setSelectionRange(reference, reference);
    }""", reference)
    field.dispatch_event("input")
    assert field.evaluate("field => field.getBoundingClientRect().height > visualViewport.height")
    visible_caret(page)
    assert field.evaluate("field => field.selectionStart") == reference
    field.evaluate("field => field.style.removeProperty('height')")


def open_comment_editor(page, field, selector, action_selector):
    summary = page.locator(".record-addenda > summary").filter(
        has=page.locator(".record-comment-open"))
    opener = summary.locator(".record-comment-open")
    closer = summary.locator(".record-comment-close")
    expect(field).to_be_hidden()
    opener.tap()
    expect(closer).to_be_visible()
    visible_between_keyboard(page, selector)
    visible_between_keyboard(page, action_selector)
    expect(field).not_to_be_focused()
    assert page.evaluate("document.body.style.getPropertyValue('--keyboard-bottom-space')") == ""

    previous = page.locator("ol.record-replies > li").last
    assert previous.evaluate("""(comment, actionSelector) => {
      const top = comment.getBoundingClientRect().top;
      const bottom = document.querySelector(actionSelector).getBoundingClientRect().bottom;
      const viewport = window.visualViewport;
      return bottom - top > viewport.height - 24 ||
        (top >= viewport.offsetTop && bottom <= viewport.offsetTop + viewport.height);
    }""", action_selector), "Opening the editor hid the preceding comment although it would fit"
    scroll = page.evaluate("window.scrollY")
    frame(page)
    assert abs(page.evaluate("window.scrollY") - scroll) <= 1, "Opening the comment scrolled more than once"

    draft = "開閉しても残る下書きです。"
    field.fill(draft)
    closer.tap()
    expect(field).to_be_hidden()
    opener.tap()
    expect(closer).to_be_visible()
    expect(field).to_have_value(draft)
    expect(field).not_to_be_focused()
    visible_between_keyboard(page, selector)
    visible_between_keyboard(page, action_selector)


def check_comment_composition(page, field, selector, action_selector, *, paired=True):
    action_url = field.evaluate("field => field.form.action")
    sent = []

    def record_submission(request):
        if request.method in ("POST", "PATCH") and request.url == action_url:
            sent.append(request)

    page.on("request", record_submission)
    original = "前の行です。"
    added = "日本語候補"
    field.fill(original)
    field.evaluate("field => field.setSelectionRange(field.value.length, field.value.length)")
    page.evaluate("setKeyboardViewport(310, 30)")
    visible_between_keyboard(page, selector)
    visible_between_keyboard(page, action_selector)
    field.dispatch_event("compositionstart", {"data": added})
    field.evaluate("""(field, added) => {
      field.setRangeText(added, field.selectionStart, field.selectionEnd, "end");
      field.dispatchEvent(new InputEvent("input", {bubbles: true, isComposing: true}));
    }""", added)
    page.evaluate("setKeyboardViewport(225, 65)")
    visible_between_keyboard(page, selector)
    if paired:
        visible_between_keyboard(page, action_selector)
    field.dispatch_event("keydown", {"key": "Enter", "code": "Enter", "isComposing": True, "bubbles": True})
    field.dispatch_event("compositionend", {"data": added})
    expect(field).to_be_focused()
    assert field.evaluate("field => field.selectionStart") == len(original + added)
    page.evaluate("setKeyboardViewport(270, 40)")
    field.press("Enter")
    expect(field).to_have_value(original + added + "\n")
    visible_between_keyboard(page, selector)
    visible_between_keyboard(page, action_selector)
    assert not sent, "IME confirmation or inserting a newline submitted the form"
    page.remove_listener("request", record_submission)


def check_comment_correction(page, final_line, draft):
    item = page.get_by_role("listitem").filter(has=page.get_by_text(final_line, exact=False))
    item_id = item.get_attribute("id")
    item = page.locator(f"#{item_id}")
    edit = item.get_by_role("link", name="このコメントを訂正する", exact=True)
    edit.click()
    page.get_by_label("訂正後の本文", exact=True).fill("保存しない下書き")
    page.get_by_role("link", name="保存せずに戻る", exact=True).click()
    expect(item.locator(".consultation-body")).to_be_visible()
    assert item.locator(".consultation-body").text_content() == draft
    expect(page.locator("[data-record-comment-notice]")).to_have_count(0)
    visible_between_keyboard(page, f"#{item_id} .record-entry-meta")
    edit.click()
    correction = page.get_by_label("訂正後の本文", exact=True)
    expect(correction).to_have_value(draft)
    check_comment_composition(page, correction, "#correction_body", "form:has(#correction_body) input[type=submit]",
                              paired=False)
    corrected = draft + "\nレモンは別添えでお願いします！"
    correction.fill(corrected)
    url = correction.evaluate("field => field.form.action")
    sent = []
    page.on("request", lambda request: sent.append(request) if request.method in ("POST", "PATCH")
            and request.url == url else None)
    submit = page.get_by_role("button", name="訂正を保存する", exact=True)
    scroll_to_action(page, submit, keyboard_closes=True, align=False)
    expect(item.get_by_role("status")).to_have_text("訂正を保存しました。")
    expect(page.locator("[data-record-comment-notice]")).to_have_count(1)
    assert item.locator(".consultation-body").text_content() == corrected
    visible_between_keyboard(page, f"#{item_id} .record-entry-meta")
    item.get_by_role("link", name="訂正履歴を見る", exact=True).click()
    expect(page.get_by_role("heading", name="訂正履歴", exact=True)).to_be_visible()
    assert page.locator("section .consultation-body").all_text_contents() == [draft, corrected]
    page.get_by_role("link", name="記録に戻る", exact=True).click()
    visible_between_keyboard(page, f"#{item_id} .record-entry-meta")
    expect(page.locator("[data-record-comment-notice]")).to_have_count(0)
    page.wait_for_function("location.hash === ''")
    page.reload()
    page.go_back()
    page.go_forward()
    expect(item.locator(".consultation-body")).to_be_visible()
    expect(page.locator("[data-record-comment-notice]")).to_have_count(0)
    assert len(sent) == 1, "One tap must save a comment correction only once"


def check_comment_list_position(page, title):
    card = page.locator(".record-card").filter(has=page.get_by_role("link", name=title, exact=True))
    details = card.locator("details.record-addenda")
    summary = details.locator("summary")
    expect(card.get_by_role("heading", name=title, exact=True)).to_be_in_viewport()
    for attempt in range(2):
        if attempt:
            page.reload()
        # A long shared record can put the closed disclosure below its card heading.
        # Scroll to the control before measuring, as someone reading that card would.
        bounds = summary.bounding_box()
        if bounds["y"] < 0 or bounds["y"] + bounds["height"] > page.viewport_size["height"]:
            page.evaluate("amount => window.scrollBy({ top: amount, behavior: 'instant' })",
                          bounds["y"] - page.viewport_size["height"] / 2)
        expect(summary).to_be_in_viewport(ratio=0.95)
        before = page.evaluate("window.scrollY")
        summary.tap()
        expect(details).to_have_attribute("open", "")
        frame(page)
        first = details.locator(".record-addendum-body").first
        assert first.evaluate("""(body, before) => {
          const summary = body.closest('details').querySelector('summary').getBoundingClientRect();
          const first = body.getBoundingClientRect();
          const top = visualViewport.offsetTop;
          const bottom = top + visualViewport.height;
          const moved = window.scrollY - before;
          const end = Math.min(first.bottom, first.top + 32);
          const couldReadBefore = summary.top + moved >= top && end + moved <= bottom;
          return summary.top >= top && end <= bottom && (!couldReadBefore || Math.abs(moved) <= 1);
        }""", before), "Expanding a list card moved the reading position unnecessarily"
        before_close = page.evaluate("window.scrollY")
        summary.tap()
        expect(details).not_to_have_attribute("open", "")
        frame(page)
        assert page.evaluate("""before => {
          const max = document.scrollingElement.scrollHeight - document.scrollingElement.clientHeight;
          return Math.abs(window.scrollY - Math.min(max, before)) <= 1;
        }""", before_close), "Closing list comments changed the reading position"


def check_addendum(page, title, comment=False):
    page.get_by_role("link", name=title, exact=True).click()
    field = page.get_by_label("コメントの本文" if comment else "追記の本文", exact=True)
    selector = "textarea[name='addendum[body]']"
    action_selector = "form:has(textarea[name='addendum[body]']) input[type=submit]"
    if comment:
        open_comment_editor(page, field, selector, action_selector)
        check_comment_composition(page, field, selector, action_selector)
        page.evaluate("setKeyboardViewport()")
        frame(page)
    else:
        page.get_by_text("自分の経験を追記する", exact=True).click()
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
    if page.viewport_size["width"] == 390:
        if comment:
            page.evaluate("setKeyboardViewport(145, 65)")
        check_tall_editor(page, field, draft.index("確認用の文章 16"))
        if comment:
            assert page.evaluate("""actionSelector => {
              const button = document.querySelector(actionSelector).getBoundingClientRect();
              const viewport = window.visualViewport;
              const maxScroll = document.scrollingElement.scrollHeight - document.scrollingElement.clientHeight;
              return button.bottom - (maxScroll - window.scrollY) <= viewport.offsetTop + viewport.height;
            }""", action_selector), "The primary action could not be reached with the short keyboard viewport"
            page.evaluate("setKeyboardViewport(240, 50)")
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
    if comment:
        visible_caret(page)
    else:
        visible_between_keyboard(page, selector)
    page.evaluate("setKeyboardViewport()")
    frame(page)
    assert page.evaluate("document.scrollingElement.scrollHeight") < original_height + 120

    field.fill(draft)
    page.evaluate("setKeyboardViewport(225, 35)")
    visible_between_keyboard(page, selector)
    saved = []
    page.on("request", lambda request: saved.append(request) if request.method == "POST" and request.url.endswith("/addenda") else None)
    scroll_to_action(page, action, keyboard_closes=comment)
    expect(page.get_by_role("status").filter(has_text="コメントを投稿しました" if comment else "経験を追記しました")).to_be_visible()
    assert len(saved) == 1
    expect(page.get_by_text(final_line, exact=False)).to_have_count(1)
    page.evaluate("setKeyboardViewport()")
    if comment and page.viewport_size["width"] == 390:
        check_comment_correction(page, final_line, draft)
        page.evaluate("setKeyboardViewport()")
    page.get_by_role("link", name="チームの記録に戻る", exact=False).click()
    expect(page.get_by_role("searchbox", name="キーワード", exact=True)).to_be_visible()
    if comment and page.viewport_size["width"] == 390:
        check_comment_list_position(page, title)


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
    title.press("Shift+Tab")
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


def keyboard_spacing(page):
    return page.evaluate('document.body.style.getPropertyValue("--keyboard-bottom-space")')


def check_zoomed_composer(page):
    page.get_by_role("link", name="みんなに聞く", exact=True).click()
    title = page.get_by_label("一覧の表題", exact=True)
    body = page.get_by_label("相談文", exact=True)
    title.focus()
    before_zoom = page.evaluate("scrollY")
    page.evaluate("setKeyboardViewport(innerHeight / 2, 25, 2)")
    frame(page)
    assert keyboard_spacing(page) == ""
    assert page.evaluate("scrollY") == before_zoom

    page.evaluate("setKeyboardViewport(240, 55, 2)")
    page.wait_for_function('document.body.style.getPropertyValue("--keyboard-bottom-space") !== ""')
    visible_between_keyboard(page, "#consultation_title")
    title.fill("拡大したまま書く表題")
    title.press("Shift+Tab")
    expect(body).to_be_focused()
    body.fill("拡大したまま本文を入力しました。")
    visible_between_keyboard(page, "#consultation_body")
    assert page.evaluate("visualViewport.scale") == 2

    page.evaluate("setKeyboardViewport(innerHeight / 2, 25, 2)")
    page.wait_for_function('document.body.style.getPropertyValue("--keyboard-bottom-space") === ""')
    expect(body).to_have_value("拡大したまま本文を入力しました。")
    assert page.evaluate("visualViewport.scale") == 2
    page.evaluate("setKeyboardViewport()")
    page.get_by_role("link", name="チームの記録に戻る", exact=True).click()
    expect(page.get_by_role("searchbox", name="キーワード", exact=True)).to_be_visible()


def check_conditional_editors(page):
    page.get_by_role("link", name=OPEN, exact=True).click()
    page.get_by_role("link", name="対応メモを書く・下書きを開く", exact=True).click()
    memo = page.get_by_label("対応メモ", exact=True)
    memo.focus()
    page.evaluate("setKeyboardViewport(245, 60)")
    memo.fill("点検時に試す対処を書き留めます。")
    visible_between_keyboard(page, "#progress_note_body")
    page.evaluate("setKeyboardViewport()")
    page.get_by_role("link", name="相談に戻る", exact=True).click()

    page.get_by_role("link", name="対応結果を記録する", exact=True).click()
    toggle = page.get_by_text("手入力で記録する", exact=True)
    outcome = page.get_by_label("対応結果", exact=True)
    expect(outcome).to_be_hidden()
    toggle.click()
    outcome.focus()
    page.evaluate("setKeyboardViewport(240, 50)")
    draft = "\n".join(f"点検した項目 {index:02}" for index in range(24))
    outcome.fill(draft)
    check_tall_editor(page, outcome, draft.index("点検した項目 16"))

    toggle.evaluate("element => element.parentElement.open = false")
    expect(outcome).to_be_hidden()
    page.wait_for_function('document.body.style.getPropertyValue("--keyboard-bottom-space") === ""')
    toggle.click()
    expect(outcome).to_have_value(draft)
    outcome.focus()
    visible_between_keyboard(page, "#outcome_body")

    outcome.fill("　 ")
    scroll_to_action(page, page.get_by_role("button", name="対応結果を確定して相談を完結する", exact=True),
                     keyboard_closes=True)
    expect(page.locator("#outcome-error")).to_have_text("対応結果を入力してください。")
    expect(outcome).to_be_visible()
    expect(outcome).to_have_value("　 ")
    outcome.focus()
    page.evaluate("setKeyboardViewport(220, 45)")
    visible_between_keyboard(page, "#outcome_body")
    outcome.fill(draft)
    scroll_to_action(page, page.get_by_role("button", name="対応結果を確定して相談を完結する", exact=True),
                     keyboard_closes=True)
    expect(page.get_by_role("heading", name="対応結果", exact=True)).to_be_visible()
    expect(page.get_by_text("点検した項目 23", exact=False)).to_be_visible()
    page.get_by_role("link", name="チームの記録に戻る", exact=True).click()
    expect(page.get_by_role("searchbox", name="キーワード", exact=True)).to_be_visible()


def check_reply_correction(page):
    page.get_by_role("link", name=REPLY_TARGET, exact=True).click()
    reply = page.get_by_label("返信の本文", exact=True)
    reply.fill("　 ")
    page.evaluate("setKeyboardViewport(240, 50)")
    visible_between_keyboard(page, "#reply_body")
    send = page.get_by_role("button", name="返信する", exact=True)
    scroll_to_action(page, send, keyboard_closes=True)
    expect(page.locator("#reply-error")).to_have_text("返信の本文を入力してください。")
    expect(reply).to_have_value("　 ")

    initial_reply = "チェック表の二番目を確認してください。"
    reply.fill(initial_reply)
    page.evaluate("setKeyboardViewport(200, 55)")
    visible_between_keyboard(page, "#reply_body")
    scroll_to_action(page, send, keyboard_closes=True)

    item = page.get_by_role("listitem").filter(has=page.get_by_text(initial_reply, exact=True))
    item.get_by_role("link", name="この投稿を訂正する", exact=True).click()
    correction = page.get_by_label("訂正後の本文", exact=True)
    expect(correction).to_have_value(initial_reply)
    correction.focus()
    page.evaluate("setKeyboardViewport(235, 40)")
    visible_between_keyboard(page, "#correction_body")
    corrected_reply = "チェック表の三番目を確認してください。"
    correction.fill(corrected_reply)
    visible_between_keyboard(page, "#correction_body")
    scroll_to_action(page, page.get_by_role("button", name="訂正を保存する", exact=True), keyboard_closes=True)
    expect(page.get_by_role("status")).to_have_text("訂正を保存しました。")
    expect(page.get_by_text(corrected_reply, exact=True)).to_be_visible()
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

    page.locator('button[data-action~="trial-studio#open"]').click()
    field.focus()
    page.evaluate("setKeyboardViewport(innerHeight / 2, 25, 2)")
    frame(page)
    assert dialog.get_attribute("data-keyboard-dialog") is None
    page.evaluate("setKeyboardViewport(200, 35, 2)")
    page.wait_for_function("document.querySelector('.trial-window').hasAttribute('data-keyboard-dialog')")
    visible_between_keyboard(page, ".trial-window input[type=search]")
    assert page.evaluate("document.scrollingElement.scrollTop") == height
    page.evaluate("setKeyboardViewport(innerHeight / 2, 25, 2)")
    page.wait_for_function("!document.querySelector('.trial-window').hasAttribute('data-keyboard-dialog')")
    assert page.evaluate("visualViewport.scale") == 2
    page.evaluate("setKeyboardViewport()")
    dialog.locator('button[data-action~="trial-studio#close"]').click()
    expect(dialog).to_be_hidden()


def open_trial(page):
    page.get_by_role("button", name="まずは体験してみる", exact=True).click()
    expect(page.get_by_role("heading", name="体験チームへようこそ！", exact=True)).to_be_visible()


def check_practice(page):
    rings = page.locator(".record-card").filter(
        has=page.get_by_role("link", name="棚のリング、8個のうち7個使える？", exact=True)
    )
    rings.get_by_text("この答え、どうやって整ったの？", exact=False).click()
    rings.get_by_text("AIでやりとりを整えてみる", exact=False).click()
    rings.get_by_role("link", name="仲間からの返信を見る", exact=True).click()
    expect(page.get_by_role("heading", name="練習用の相談", exact=True)).to_be_visible()
    outcome = page.get_by_label("対応結果", exact=True)
    example = page.get_by_role("button", name="入力例を使う", exact=True)
    save = page.get_by_role("button", name="結果を記録して完結する", exact=True)
    status = page.locator(".trial-answer-status")
    saved = []
    page.on("request", lambda request: saved.append(request) if request.method == "POST" else None)

    expect(status).to_be_empty()
    expect(status).to_have_css("background-color", "rgba(0, 0, 0, 0)")
    document_top = "field => field.getBoundingClientRect().top + window.scrollY"
    empty_input_top = outcome.evaluate(document_top)
    example.tap()
    expect(outcome).to_have_value(PRACTICE_EXAMPLE)
    expect(outcome).not_to_be_focused()
    expect(status).to_have_text("✓ 入力例を反映しました")
    expect(example).to_be_disabled()
    expect(save).to_be_in_viewport(ratio=1)
    assert abs(outcome.evaluate(document_top) - empty_input_top) <= 1, "The example notice moved the input"
    assert not saved, "Inserting the practice example submitted the form"

    outcome.fill("途中で編集した下書きです。")
    expect(status).to_be_empty()
    assert abs(outcome.evaluate(document_top) - empty_input_top) <= 1, "Clearing the example notice moved the input"
    page.reload()
    expect(outcome).to_have_value("途中で編集した下書きです。")
    expect(example).to_be_disabled()
    expect(status).to_be_empty()

    outcome.fill("　 ")
    save.click()
    expect(page.locator("#outcome-error")).to_have_text("対応結果を入力してください。")
    expect(outcome).to_have_value("　 ")
    expect(example).to_be_disabled()
    expect(status).to_be_empty()
    saved.clear()

    outcome.fill("")
    expect(example).to_be_enabled()
    example.focus()
    example.press("Enter")
    expect(example).to_be_focused()
    expect(outcome).to_have_value(PRACTICE_EXAMPLE)
    expect(status).to_have_text("✓ 入力例を反映しました")
    assert not saved, "Using the keyboard to insert the example submitted the form"

    page.keyboard.press("Tab")
    expect(outcome).to_be_focused()
    page.evaluate("setKeyboardViewport(295, 55)")
    visible_between_keyboard(page, "#outcome_body")
    visible_between_keyboard(page, "[data-trial-answer-target='submit']")
    draft = "姿勢を確認し、腰の位置が変わりました。\n次回も使う内容を記録します。"
    addition = " 変換後の追記です。"
    outcome.fill(draft)
    expect(status).to_be_empty()
    expect(example).to_be_disabled()
    outcome.dispatch_event("compositionstart", {"data": "姿勢"})
    outcome.evaluate("""(field, addition) => {
      field.value += addition
      field.dispatchEvent(new InputEvent('input', {bubbles: true, isComposing: true}))
    }""", addition)
    stored = "field => sessionStorage.getItem(field.form.dataset.trialAnswerKeyValue)"
    assert outcome.evaluate(stored) == draft
    outcome.dispatch_event("keydown", {"key": "Enter", "isComposing": True, "bubbles": True})
    assert not saved, "IME confirmation submitted the practice form"
    outcome.dispatch_event("compositionend", {"data": addition})
    expect(outcome).to_have_value(draft + addition)
    assert outcome.evaluate(stored) == draft + addition
    visible_between_keyboard(page, "[data-trial-answer-target='submit']")
    scroll_to_action(page, save, keyboard_closes=True, align=False)
    expect(page.get_by_role("heading", name="あなたの経験が、チームの知識になりました！", exact=True)).to_be_visible()
    expect(page.get_by_text(re.compile("次回も使う内容を記録します。 変換後の追記です。"))).to_be_visible()
    assert len(saved) == 1, "One click must submit the practice result only once"


if __name__ == "__main__":
    ordinary, trial, password = seed_accounts()
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            for width in (320, 390, 440, 1200):
                emulated = width < 500
                page = browser.new_page(viewport={"width": width, "height": 768},
                                        is_mobile=emulated, has_touch=emulated)
                page.add_init_script(MOCK_VIEWPORT)
                sign_in(page, ordinary, password, check_keyboard=width == 390)
                page.get_by_role("link", name=NORMAL_TEAM, exact=True).click()
                if emulated:
                    check_addendum(page, COMPLETED)
                    check_addendum(page, SHARE, comment=True)
                if width == 390:
                    check_composer_rotation(page)
                    check_zoomed_composer(page)
                    check_conditional_editors(page)
                    check_reply_correction(page)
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
