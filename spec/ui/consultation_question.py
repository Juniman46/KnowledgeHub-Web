"""Exercise the Rails question partial with the app's CSS and Stimulus, without sending a request to AI."""

import subprocess

from playwright.sync_api import expect


def check_consultation_question(browser):
    fragment = subprocess.check_output(
        ["bin/rails", "runner", "-"],
        input="""
abort unless Rails.env.test?
print ApplicationController.render(partial: "outcomes/question",
                                   locals: { body: "今日のクラスにリングが7個必要です。", speaker: "ユイ", version_no: 1 })
""",
        text=True,
    )
    page = browser.new_page(viewport={"width": 375, "height": 812})
    try:
        page.goto("http://127.0.0.1:3000/session/new")
        # Mount the isolated partial in the same shell as the review form.
        page.locator(".studio-shell").evaluate(
            """(shell, html) => {
              shell.innerHTML = '<main class="completion-page"><form class="completion-stack"></form></main>'
              shell.querySelector('form').innerHTML = html
            }""", fragment,
        )
        body = page.locator("#outcome-question-body")
        button = page.locator(".completion-question button")
        expect(body).to_be_visible()
        expect(button).to_be_hidden()
        one_line = body.bounding_box()["height"]

        long_text = "今日のクラスにリングが7個必要です。\n" + "受付で借りられるか確認したいです。" * 5
        body.evaluate("(p, text) => p.textContent = text", long_text)
        expect(button).to_be_visible()
        expect(button).to_have_accessible_name("全文を読む")
        assert body.bounding_box()["height"] == one_line
        button.click()
        expect(button).to_have_attribute("aria-expanded", "true")
        expect(button).to_have_accessible_name("閉じる")
        expect(body).to_have_text(long_text)
        assert body.evaluate("p => p.clientHeight === p.scrollHeight")
        assert body.bounding_box()["height"] > one_line
        button.press("Enter")
        expect(button).to_have_attribute("aria-expanded", "false")
        assert body.bounding_box()["height"] == one_line

        # A single continuous line can fit after rotation, then wrap again on a phone.
        body.evaluate("p => p.textContent = 'W'.repeat(30)")
        page.set_viewport_size({"width": 844, "height": 390})
        expect(button).to_be_hidden()
        page.set_viewport_size({"width": 320, "height": 640})
        expect(button).to_be_visible()
        assert body.bounding_box()["height"] == one_line
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    finally:
        page.close()
