"""Verify the saved ring comparison with first-run motion and native details."""

import re

from playwright.sync_api import expect, sync_playwright

from guided_trial import register
from personal_invitations import sign_in

MOBILE = {"width": 390, "height": 844}
RESULT = "【結果】"
NOTE = "体験用の保存済み要約です。入力内容は外部AIに送信しません。"
REVEALING = re.compile(r"\bis-revealing\b")
EXPLANATION = "仲間のいろんな声をもとに、AIがわかりやすい文章に整えています。"


def open_ring(page):
    panel = page.locator(".guided-trial-summary")
    panel.locator(".guided-trial-example > summary").click()
    expect(panel.get_by_text(EXPLANATION, exact=True)).to_have_css("opacity", "1")
    expect(panel).not_to_have_attribute("data-trial-narration-state", re.compile("waiting|playing"))
    sources = panel.locator(".guided-trial-sources")
    expect(sources.locator("strong")).to_have_text(["ミナ", "Candy", "ナオ", "ユイ"])
    expect(sources.get_by_text("相談者・対応メモ", exact=True)).to_be_visible()
    expect(sources.locator("mark").first).to_have_css("background-color", "rgba(0, 0, 0, 0)")
    expect(panel.get_by_role("heading", name=RESULT, exact=True)).to_be_hidden()
    panel.get_by_text("AIでやりとりを整えてみる", exact=False).click()
    return panel


def verify_result(panel):
    expect(panel.get_by_role("heading", name=RESULT, exact=True)).to_be_visible()
    expect(panel.get_by_text("✓ 整った記録を表示中", exact=False)).to_be_visible()
    expect(panel.locator(".guided-trial-sources mark").first).to_have_css("background-color", "rgb(246, 233, 182)")
    panel.get_by_text("補足を見る", exact=True).click()
    expect(panel.locator(".record-supplements[open]")).to_be_visible()
    expect(panel.get_by_text("これが、ナレハブの『整う』です。", exact=True)).to_be_visible()


def try_comparison(browser):
    with browser.new_context(viewport=MOBILE) as context:
        page = context.new_page()
        email, password = register(page)
        page.get_by_role("button", name="まずは体験してみる", exact=True).click()
        expect(page).to_have_url(re.compile(r"/teams/\d+/records$"))
        page.get_by_role("link", name="「リング」で探してみる", exact=True).click()
        expect(page.locator(".record-card")).to_have_count(2)
        searches = page.url
        intro = page.locator(".guided-trial-summary")
        intro.get_by_text("実は、この答え。", exact=True).scroll_into_view_if_needed()
        expect(intro).to_have_attribute("data-trial-narration-state", "playing")
        expect(intro.get_by_text(EXPLANATION, exact=True)).to_have_css("animation-delay", "0.6s")
        panel = open_ring(page)
        expect(panel).to_have_class(REVEALING)
        expect(panel.locator(".guided-trial-sources mark").first).to_have_css("background-image", re.compile("linear-gradient"))
        expect(panel.locator(".guided-trial-sources mark").last).to_have_css("background-size", re.compile(r"^0(?:%|px) 100%$"))
        expect(panel.get_by_role("link", name="仲間からの返信を見る", exact=True)).to_be_enabled()
        panel.get_by_text(NOTE, exact=True).click()
        expect(panel).not_to_have_class(REVEALING)
        verify_result(panel)
        panel.get_by_role("link", name="元のやりとりと見比べる", exact=True).click()
        expect(panel.get_by_role("heading", name="仲間3人の返信と相談者の対応メモ")).to_be_in_viewport()

        page.reload()
        intro.get_by_text("実は、この答え。", exact=True).scroll_into_view_if_needed()
        expect(intro).not_to_have_attribute("data-trial-narration-state", re.compile("waiting|playing"))
        panel = open_ring(page)
        expect(panel).not_to_have_class(REVEALING)
        verify_result(panel)

    with browser.new_context(viewport=MOBILE) as context:
        page = context.new_page()
        sign_in(page, email, password)
        page.goto(searches)
        panel = open_ring(page)
        expect(panel).to_have_class(REVEALING)
        page.keyboard.press("Escape")
        expect(panel).not_to_have_class(REVEALING)
        verify_result(panel)

    for preferences in ({"reduced_motion": "reduce"}, {"java_script_enabled": False}):
        with browser.new_context(viewport=MOBILE, **preferences) as context:
            page = context.new_page()
            sign_in(page, email, password)
            page.goto(searches)
            panel = open_ring(page)
            expect(panel).not_to_have_class(REVEALING)
            verify_result(panel)


if __name__ == "__main__":
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            try_comparison(browser)
        finally:
            browser.close()
