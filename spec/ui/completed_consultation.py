"""Exercise the completed record on a phone with an actual corrected reply."""

from playwright.sync_api import expect


def check_completed_consultation(page, reply):
    page.set_viewport_size({"width": 390, "height": 844})
    question = page.locator("#outcome-question-body")
    toggle = page.locator(".completion-question button")
    history = page.locator("details.record-history")
    advice = history.get_by_text(reply, exact=True)
    expect(toggle).to_have_accessible_name("全文を読む")
    expect(advice).to_be_hidden()
    expect(history.locator("summary")).to_contain_text("仲間の返信 1件・対応メモ 0件")
    assert question.evaluate("p => p.clientHeight < p.scrollHeight")
    toggle.click()
    expect(toggle).to_have_attribute("aria-expanded", "true")
    assert question.evaluate("p => p.clientHeight === p.scrollHeight")
    expect(advice).to_be_hidden()
    history.locator("summary").click()
    expect(advice).to_be_visible()
    expect(history.get_by_role("link", name="訂正履歴を見る")).to_be_visible()
    toggle.press("Enter")
    expect(toggle).to_have_attribute("aria-expanded", "false")
    expect(advice).to_be_visible()
    history.locator("summary").press("Enter")
    expect(advice).to_be_hidden()

    actions = page.locator(".outcome-actions")
    actions.get_by_role("button", name="助かった", exact=True).click()
    expect(actions.get_by_role("button", name="助かったを取り消す", exact=True)).to_be_visible()
    expect(actions.locator(".record-helpful-count")).to_have_text("対応結果への助かった 1件")
    actions.locator("summary").click()
    editor = actions.get_by_label("追記の本文", exact=True)
    expect(editor).to_be_visible()
    assert editor.bounding_box()["width"] > actions.bounding_box()["width"] * .9
    page.set_viewport_size({"width": 320, "height": 640})
    expect(editor).to_be_visible()
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
