"""Verify the saved ring comparison with first-run motion and native details."""

import re

from playwright.sync_api import expect, sync_playwright

from guided_trial import register
from personal_invitations import sign_in

MOBILE = {"width": 390, "height": 844}
RESULT = "【結果】"
NOTE = "体験用の保存済み要約です。入力内容は外部AIに送信しません。"
CONVERSATION = "仲間3人の返信と相談者の対応メモ"
REVEALING = re.compile(r"\bis-revealing\b")
EXPLANATION = "仲間のいろんな声をもとに、AIがわかりやすい文章に整えています。"


def open_ring(page, check_position=False, check_progress=True):
    panel = page.locator(".guided-trial-summary")
    summary = panel.locator(".guided-trial-example > summary")
    if check_position:
        summary.evaluate("""summary => {
          scrollBy(0, summary.getBoundingClientRect().bottom - visualViewport.height + 75);
        }""")
    summary.click()
    expect(panel.get_by_text(EXPLANATION, exact=True)).to_have_css("opacity", "1")
    expect(panel.get_by_text(NOTE, exact=True)).to_be_visible()
    expect(panel).not_to_have_attribute("data-trial-narration-state", re.compile("waiting|playing"))
    sources = panel.locator(".guided-trial-sources")
    expect(sources.locator("strong")).to_have_text(["ミナ", "Candy", "ナオ", "ユイ"])
    expect(sources.get_by_text("相談者・対応メモ", exact=True)).to_be_visible()
    expect(sources.locator("mark").first).to_have_css("background-color", "rgba(0, 0, 0, 0)")
    expect(panel.get_by_role("heading", name=RESULT, exact=True)).to_be_hidden()
    arrangement = panel.get_by_text("AIでやりとりを整えてみる", exact=False)
    if check_position:
        page.wait_for_function("""() => {
          const first = document.querySelector('.guided-trial-conversation-heading').getBoundingClientRect()
          const mina = document.querySelector('.guided-trial-sources li').getBoundingClientRect()
          const control = document.querySelector('.guided-trial-arrangement > summary').getBoundingClientRect()
          const top = visualViewport.offsetTop
          const height = visualViewport.height
          return first.top >= top + 6 && first.top <= top + 25 &&
            mina.top >= first.bottom && mina.bottom < top + height &&
            (control.bottom - first.top > height - 24 || control.bottom <= top + height - 6)
        }""")
    terminology_url = panel.get_attribute("data-trial-ring-terminology-url-value")
    if terminology_url and check_progress:
        expect(panel.locator("[data-trial-progress-polish]")).to_have_text("② まとめる")
        with page.expect_response(lambda response: response.url.endswith(terminology_url)) as response_info:
            arrangement.click()
        response = response_info.value
        assert response.request.method == "POST" and response.status == 204
        expect(panel.locator("[data-trial-progress-polish]")).to_have_text("② 整う")
    else:
        arrangement.click()
    return panel


def verify_result(panel):
    expect(panel.get_by_role("heading", name=RESULT, exact=True)).to_be_visible()
    expect(panel.get_by_text("✓ 整った記録を表示中", exact=False)).to_be_visible()
    expect(panel.locator(".guided-trial-sources mark").first).to_have_css("background-color", "rgb(246, 233, 182)")
    panel.get_by_text("補足を見る", exact=True).click()
    expect(panel.locator(".record-supplements[open]")).to_be_visible()
    expect(panel.get_by_text("これが、ナレハブの『整う』です。", exact=True)).to_be_visible()
    expect(panel.get_by_text("黄色い部分は、AIが記録をまとめるときに参考にしたところです。", exact=True)).to_be_visible()


def record_mark_visibility(panel):
    panel.evaluate("""panel => {
        const log = [];
        panel.revealLog = log;
        const observer = new MutationObserver(changes => {
            for (const { target } of changes) {
                if (target.dataset.trialRingMark !== 'revealing') continue;
                const { top, bottom, height } = target.querySelector("mark").getBoundingClientRect();
                const viewport = visualViewport;
                log.push({
                    name: target.querySelector("strong").textContent,
                    top, bottom, height,
                    visibleTop: viewport.offsetTop,
                    visibleBottom: viewport.offsetTop + viewport.height,
                });
            }
        });
        observer.observe(panel, { subtree: true, attributes: true, attributeFilter: ["data-trial-ring-mark"] });
    }""")


def expect_full_first_reveal(panel):
    expect(panel).not_to_have_class(REVEALING, timeout=12000)
    events = panel.evaluate("panel => panel.revealLog")
    assert [event["name"] for event in events] == ["ミナ", "Candy", "ナオ", "ユイ"], events
    for event in events:
        assert event["height"] > 0, event
        assert event["top"] >= event["visibleTop"] + 5, event
        assert event["bottom"] <= event["visibleBottom"] - 5, event
    heading = panel.get_by_role("heading", name=RESULT, exact=True)
    assert heading.evaluate("""heading => {
        const viewport = visualViewport;
        const top = heading.getBoundingClientRect().top;
        const bottom = heading.nextElementSibling.getBoundingClientRect().bottom;
        return top >= viewport.offsetTop + 5 &&
          bottom <= viewport.offsetTop + viewport.height - 5;
    }""")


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
        record_mark_visibility(intro)
        panel = open_ring(page, check_position=True)
        expect(panel).to_have_class(REVEALING)
        expect(panel.locator(".guided-trial-sources mark").first).to_have_css("background-image", re.compile("linear-gradient"))
        expect(panel.locator(".guided-trial-sources mark").last).to_have_css("background-size", re.compile(r"^0(?:%|px) 100%$"))
        expect(panel.get_by_role("link", name="仲間からの返信を見る", exact=True)).to_be_enabled()
        expect_full_first_reveal(panel)
        verify_result(panel)
        panel.get_by_role("link", name="元のやりとりと見比べる", exact=True).click()
        expect(panel.get_by_role("heading", name=CONVERSATION, exact=True)).to_be_in_viewport(ratio=1)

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

    for width in (320, 440):
        with browser.new_context(viewport={"width": width, "height": 700}) as context:
            page = context.new_page()
            sign_in(page, email, password)
            page.goto(searches)
            page.evaluate("document.documentElement.style.fontSize = '125%'")
            panel = page.locator(".guided-trial-summary")
            record_mark_visibility(panel)
            open_ring(page, check_position=True)
            expect(panel).to_have_class(REVEALING)
            expect_full_first_reveal(panel)
            verify_result(panel)

    with browser.new_context(viewport={"width": 320, "height": 600}) as context:
        page = context.new_page()
        sign_in(page, email, password)
        page.goto(searches)
        panel = page.locator(".guided-trial-summary")
        panel.locator(".guided-trial-sources li .consultation-body").first.evaluate(
            "body => body.append('できるだけ早めに準備したいです。'.repeat(75))"
        )
        panel.locator(".guided-trial-example > summary").click()
        page.wait_for_function("""() => {
            const top = visualViewport.offsetTop;
            const bottom = top + visualViewport.height;
            const heading = document.querySelector(".guided-trial-conversation-heading").getBoundingClientRect();
            const first = document.querySelector(".guided-trial-sources li p").getBoundingClientRect();
            return heading.top >= top + 6 && heading.bottom < first.top &&
              first.bottom < bottom && document.documentElement.scrollWidth <= innerWidth;
        }""")

    for preferences in ({"reduced_motion": "reduce"}, {"java_script_enabled": False}):
        with browser.new_context(viewport=MOBILE, **preferences) as context:
            page = context.new_page()
            sign_in(page, email, password)
            page.goto(searches)
            panel = open_ring(page, check_progress=preferences.get("java_script_enabled", True))
            expect(panel).not_to_have_class(REVEALING)
            verify_result(panel)

    for width, height, text_size in ((320, 680, "125%"), (440, 1000, "100%")):
        with browser.new_context(viewport={"width": width, "height": height}, reduced_motion="reduce") as context:
            page = context.new_page()
            sign_in(page, email, password)
            page.goto(searches)
            page.evaluate("size => { document.documentElement.style.fontSize = size }", text_size)
            panel = open_ring(page, check_position=True)
            expect(panel).not_to_have_class(REVEALING)
            verify_result(panel)
            comparison = panel.get_by_role("link", name="元のやりとりと見比べる", exact=True)
            assert comparison.evaluate("link => link.scrollWidth <= link.clientWidth")
            if text_size == "100%":
                assert comparison.evaluate("""link => {
                  const text = document.createRange()
                  text.selectNodeContents(link)
                  return text.getClientRects().length === 1
                }""")


if __name__ == "__main__":
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            try_comparison(browser)
        finally:
            browser.close()
