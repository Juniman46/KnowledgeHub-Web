"""Exercise the finale against real CSS animations and an authenticated trial search."""

import re
from urllib.parse import urlsplit

from playwright.sync_api import expect, sync_playwright

from guided_trial import ANSWER, CURRENT_STAGE, register
from personal_invitations import ORIGIN, sign_in
from trial_video import check_video_failure, check_video_playback, check_video_skip, open_player, video_requests


MOBILE = {"width": 390, "height": 844}
HANDOFF = '[data-trial-narration-key-value^="handoff/"]'
ENDING = '[data-trial-narration-key-value^="ending/"]'
KNOWLEDGE = '[data-trial-line="knowledge"]'
CLOSING = '[data-trial-line="closing"]'
STATE = "data-trial-narration-state"
PHASE = "data-trial-narration-phase"


def save_ring_practice(page):
    account = register(page)
    page.get_by_role("button", name="まずは体験してみる", exact=True).click()
    expect(page).to_have_url(re.compile(r"/teams/\d+/records$"), timeout=15_000)
    page.get_by_role("link", name="「リング」で探してみる", exact=True).click()
    expect(page.locator(".record-card")).to_have_count(2)
    panel = page.locator(".guided-trial-summary")
    panel.locator(".guided-trial-example > summary").click()
    panel.get_by_text("AIでやりとりを整えてみる", exact=False).click()
    panel.get_by_role("link", name="仲間からの返信を見る", exact=True).click()
    example = page.get_by_role("button", name="入力例を使う", exact=True)
    body = page.locator("#outcome_body")
    example.click()
    expect(body).to_have_value(ANSWER)
    expect(body).not_to_be_focused()
    page.get_by_role("button", name="結果を記録して完結する", exact=True).click()
    expect(page.get_by_role("heading", name="あなたの経験が、チームの知識になりました！", exact=True)).to_be_visible()
    expect(page.locator(CURRENT_STAGE)).to_have_text("③ 残す")
    expect(page.get_by_text(ANSWER, exact=True)).to_be_visible()
    return account


def play(scene):
    scene.locator("[data-trial-line]").first.evaluate("line => line.scrollIntoView({ block: 'center', behavior: 'instant' })")
    expect(scene).to_have_attribute(STATE, "playing")


def play_ending(page):
    page.locator("#trial-found-record").scroll_into_view_if_needed()
    scene = page.locator(ENDING)
    expect(scene).to_have_attribute(STATE, "playing", timeout=8000)
    return scene


def visual_viewport_contains(locator):
    return locator.evaluate("""line => {
      const box = line.getBoundingClientRect();
      const view = window.visualViewport;
      const top = view?.offsetTop ?? 0;
      const bottom = top + (view?.height ?? window.innerHeight);
      return box.top >= top - 2 && box.bottom <= bottom + 2;
    }""")


def sample_ending(scene):
    return scene.evaluate("""(scene, selectors) => {
        const [knowledgeSelector, closingSelector] = selectors;
        const knowledge = scene.querySelector(knowledgeSelector);
        const closing = scene.querySelector(closingSelector);
        const animations = scene.getAnimations({ subtree: true });
        const knowledgeTiming = knowledge.getAnimations()[0].effect.getTiming();
        const closingEffect = closing.getAnimations()[0].effect;
        const closingTiming = closingEffect.getTiming();
        const closingScales = closingEffect.getKeyframes().map(frame => new DOMMatrix(frame.transform).a);
        for (const animation of animations) animation.pause();

        const elements = [...scene.querySelectorAll('[data-trial-line], [data-trial-marker], .guided-trial-finale svg')];
        function at(time) {
            for (const animation of animations) animation.currentTime = time;
            return elements.map(element => {
                const { opacity, transform, backgroundSize } = getComputedStyle(element);
                return { opacity: Number(opacity), transform, backgroundSize };
            });
        }

        const duringClosing = at(7400);
        const earlier = at(3200);
        const holdStart = at(6200);
        const holdMiddle = at(6750);
        const holdEnd = at(7299);
        return { knowledgeTiming, closingTiming, closingScales, earlier, holdStart, holdMiddle, holdEnd, duringClosing,
                 knowledgeIndex: elements.indexOf(knowledge), closingIndex: elements.indexOf(closing) };
    }""", [KNOWLEDGE, CLOSING])


def check_pacing(scene):
    delays = scene.locator(".trial-epilogue-link [data-trial-line]").evaluate_all(
        "lines => lines.map(line => Math.round(line.getAnimations()[0].effect.getTiming().delay))"
    )
    assert delays == [8150, 8750], delays
    samples = sample_ending(scene)
    knowledge = samples["knowledgeIndex"]
    closing = samples["closingIndex"]
    knowledge_timing = samples["knowledgeTiming"]
    closing_timing = samples["closingTiming"]
    knowledge_visible_at = knowledge_timing["delay"] + knowledge_timing["duration"]
    assert knowledge_visible_at == 6200, knowledge_timing
    assert closing_timing["delay"] - knowledge_visible_at == 1100, closing_timing
    assert closing_timing["duration"] == 600, closing_timing
    assert [round(scale, 2) for scale in samples["closingScales"]] == [0.95, 1.02, 1]
    assert samples["earlier"][closing]["opacity"] == 0
    assert samples["holdStart"][knowledge]["opacity"] == 1
    assert samples["holdStart"][closing]["opacity"] == 0
    assert samples["holdStart"] == samples["holdMiddle"] == samples["holdEnd"]
    assert samples["duringClosing"][closing]["opacity"] > 0


def check_first_run(browser):
    with browser.new_context(viewport=MOBILE, service_workers="block", reduced_motion="no-preference",
                             is_mobile=True, has_touch=True) as context:
        page = context.new_page()
        page.clock.install()
        media_requests = video_requests(page)
        account = save_ring_practice(page)
        saved_url = page.url
        handoff = page.locator(HANDOFF)
        expect(handoff).to_have_attribute(STATE, "playing", timeout=8000)
        assert visual_viewport_contains(handoff.locator('[data-trial-line="handoff-book"]'))
        expect(handoff).to_contain_text(re.compile(r"さっきは、\s*ユイさんの記録が\s*あなたを助けました。"))
        expect(handoff).to_contain_text(re.compile(r"あなたの記録が\s*誰かを助ける番です。"))
        expect(handoff).to_contain_text("エレファントで腰が丸まるお客様、どう声かけよ？ ナレハブで探してみよ。")
        expect(handoff).to_contain_text(re.compile(r"数日後\s*ナオ（体験ストーリー）"))
        assert handoff.locator("[data-trial-line]").evaluate_all(
            "lines => lines.map(line => Math.round(line.getAnimations()[0].effect.getTiming().delay))"
        ) == [0, 320, 930, 1980, 3020, 3690, 4880, 5430, 6050]
        expect(page.get_by_text("この練習の記録は、あなただけに見えます。", exact=True)).to_be_visible()
        expect(page.locator("#trial-found-record")).to_have_count(0)

        search = page.get_by_role("button", name="ナオさんになって記録を探す", exact=True)
        expect(search).to_be_hidden()
        expect(handoff.locator('[data-trial-line="handoff-search"]')).to_have_css("opacity", "1", timeout=8500)
        submissions = []

        def is_search(request):
            return request.method == "POST" and urlsplit(request.url).path.endswith("/search_result")

        page.on("request", lambda request: submissions.append(request) if is_search(request) else None)
        with page.expect_response(lambda response: is_search(response.request)) as result:
            search.tap()
        assert result.value.status == 303
        expect(page.get_by_role("heading", name="あなたの記録が見つかりました！", exact=True)).to_be_in_viewport()
        expect(page.locator(CURRENT_STAGE)).to_have_text("✓ 完了")
        expect(page.locator(".records-result-count")).to_have_text("2件")
        expect(page.locator(".guided-trial-found-card")).to_contain_text(ANSWER)
        assert len(submissions) == 1

        ending = page.locator(ENDING)
        expect(ending).to_have_attribute(STATE, "playing", timeout=8000)
        expect(ending.locator('[data-trial-line="opening"]')).to_have_css("opacity", "0")
        expect(ending).to_contain_text(re.compile(r"ナオ（体験ストーリー）\s*最初と今でどう違うか、私も聞いてみよ。\s*ありがとう！"))
        expect(ending).to_have_attribute(PHASE, "finale", timeout=8000)
        assert visual_viewport_contains(ending.locator('[data-trial-line="ending-book"]'))
        expect(ending).to_have_attribute(STATE, "playing")
        ratio = ending.locator(".guided-trial-finale-brand").evaluate("""brand =>
            parseFloat(getComputedStyle(brand).fontSize) / parseFloat(getComputedStyle(brand.parentElement).fontSize)
        """)
        assert abs(ratio - 1.24) < 0.01
        continuation = page.get_by_role("link", name="もう少し体験する", exact=True)
        expect(continuation).to_be_hidden()
        choices = ending.locator(".guided-trial-next-actions > a")
        expect(choices).to_have_count(3)
        assert choices.evaluate_all("links => links.map(link => link.getAttribute('aria-label') || link.textContent.trim())") == [
            "もう少し体験する", "自分のチームを作る", "招待されたチームに参加する"
        ]
        original_y = choices.first.evaluate("link => link.getBoundingClientRect().y")
        check_pacing(ending)
        assert abs(choices.first.evaluate("link => link.getBoundingClientRect().y") - original_y) < 1
        page.keyboard.press("Escape")
        expect(continuation).to_have_accessible_description("「整う」とユイさんの物語（動画・45秒）")
        assert media_requests == []

        results_url = page.url
        player = open_player(page, touch=True)
        player.get_by_role("button", name="スキップ", exact=True).tap()
        expect(page.locator("#trial-found-record")).to_have_count(0)
        media_count = len(media_requests)
        page.go_back()
        expect(page).to_have_url(results_url)
        expect_no_replay(page)
        page.reload()
        expect_no_replay(page)
        expect(player).not_to_be_visible()
        assert len(media_requests) == media_count

        page.goto(ORIGIN + "/account")
        page.get_by_role("button", name="ログアウト", exact=True).click()
        sign_in(page, *account)
        page.goto(saved_url)
        search.tap()
        expect(page.locator("#trial-found-record")).to_be_visible()
        expect_no_replay(page)
        return saved_url, page.url, {"cookies": context.cookies(), "origins": []}


def expect_ending_without_motion(page):
    ending = page.locator(ENDING)
    closing = ending.locator(CLOSING)
    expect(closing).to_have_text("それが、ナレハブです。")
    expect(closing).to_have_css("opacity", "1")
    expect(ending).not_to_have_attribute(STATE, re.compile(".+"))


def expect_no_replay(page):
    page.locator(ENDING).locator("[data-trial-line]").first.scroll_into_view_if_needed()
    page.clock.run_for(350)
    expect_ending_without_motion(page)


def check_epilogue(browser, url, authenticated):
    with browser.new_context(viewport=MOBILE, storage_state=authenticated, is_mobile=True, has_touch=True,
                             reduced_motion="no-preference") as context:
        page = context.new_page()
        media_requests = video_requests(page)
        page.goto(url)
        page.keyboard.press("Tab")
        open_player(page, touch=True).get_by_role("button", name="スキップ", exact=True).tap()
        plant = page.locator('main.trial-epilogue[data-scene="plant"]')
        party = page.locator('main.trial-epilogue[data-scene="party"]')
        invitation = plant.get_by_role("link", name="忘年会のお知らせを見る", exact=True)
        play(plant)
        expect(plant).to_contain_text("毎朝、葉っぱ拭いてる")
        expect(invitation).to_be_enabled()
        plant.locator('[data-trial-narration-target="skip"]').tap()
        expect(plant).not_to_have_attribute(STATE, re.compile(".+"))

        post = plant.locator(".record-helpful").first
        count = post.locator(".record-helpful-number")
        media_count = len(media_requests)
        expect(count).to_have_text("4件")
        for label, total in (("いいね", "5件"), ("いいねを取り消す", "4件")):
            post.get_by_role("button", name=label, exact=True).tap()
            expect(count).to_have_text(total)
            expect(invitation).to_be_visible()
            page.reload()
            expect(count).to_have_text(total)

        page.evaluate("""() => {
          window.testPartyBeats = {};
          const observer = new MutationObserver(changes => {
            for (const { target } of changes) {
              if (!target.matches('.trial-epilogue[data-scene="party"]')) continue;
              const phase = target.dataset.trialNarrationPhase;
              if (phase === "hold" || phase === "finale") {
                window.testPartyBeats[phase] ??= performance.now();
              }
            }
          });
          observer.observe(document, {
            subtree: true, attributes: true, attributeFilter: ["data-trial-narration-phase"],
          });
        }""")
        invitation.tap()
        play(party)
        expect(party).to_contain_text("ユイちゃんの分は先に確保しとくわ")
        question = party.locator('[data-trial-line="question"]')
        expect(question).to_have_css("opacity", "0")
        expect(party).to_have_attribute(PHASE, "hold", timeout=9000)
        expect(question).to_have_css("opacity", "0")
        expect(party).to_have_attribute(PHASE, "finale", timeout=9000)
        beats = page.evaluate("window.testPartyBeats")
        assert beats["finale"] - beats["hold"] >= 1490, beats
        assert visual_viewport_contains(question)
        expect(question).to_have_css("opacity", "1")
        expect(party).not_to_have_attribute(STATE, re.compile(".+"))
        expect(party).to_contain_text("誰かの顔が浮かびましたか？")
        party.get_by_role("link", name="葉っぱの話へ戻る", exact=True).tap()
        expect(plant).to_be_visible()
        expect(plant).not_to_have_attribute(STATE, re.compile(".+"))
        assert len(media_requests) == media_count


def check_no_automatic_search(browser, url, authenticated):
    with browser.new_context(viewport=MOBILE, storage_state=authenticated, reduced_motion="no-preference") as context:
        page = context.new_page()
        page.clock.install()
        page.goto(url)
        handoff = page.locator(HANDOFF)
        play(handoff)
        page.clock.run_for(10_000)
        expect(page).to_have_url(url)
        expect(handoff).not_to_have_attribute(STATE, re.compile(".+"))
        expect(page.get_by_role("button", name="ナオさんになって記録を探す", exact=True)).to_be_enabled()


def check_other_motion_preferences(browser, url, authenticated):
    for preferences in ({"reduced_motion": "reduce"}, {"java_script_enabled": False}):
        with browser.new_context(viewport=MOBILE, storage_state=authenticated, **preferences) as context:
            page = context.new_page()
            page.goto(url)
            expect_ending_without_motion(page)
            expect(page.get_by_role("link", name="自分のチームを作る", exact=True)).to_be_enabled()
            if preferences.get("java_script_enabled") is False:
                media_requests = video_requests(page)
                page.get_by_role("link", name="もう少し体験する", exact=True).click()
                expect(page.locator('main.trial-epilogue[data-scene="plant"]')).to_be_visible()
                assert media_requests == []

    for action in ("escape", "tap", "button"):
        with browser.new_context(viewport=MOBILE, storage_state=authenticated, has_touch=True,
                                 reduced_motion="no-preference") as context:
            page = context.new_page()
            page.goto(url)
            ending = play_ending(page)
            if action == "escape":
                page.keyboard.press("Escape")
            elif action == "tap":
                ending.locator('[data-trial-line="nao-speaker"]').tap()
            else:
                ending.locator('[data-trial-narration-target="skip"]').tap()
            expect_ending_without_motion(page)


def check_viewport_cancellation(browser, url, authenticated):
    for width in (320, 440):
        viewport = {"width": width, "height": 620}
        with browser.new_context(viewport=viewport, storage_state=authenticated, has_touch=True,
                                 reduced_motion="no-preference") as context:
            page = context.new_page()
            page.goto(url)
            page.evaluate("document.documentElement.style.fontSize = '125%'")
            play_ending(page)
            page.keyboard.press("PageDown")
            expect_ending_without_motion(page)
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), width

    with browser.new_context(viewport=MOBILE, storage_state=authenticated) as context:
        context.add_init_script("window.IntersectionObserver = undefined")
        page = context.new_page()
        page.goto(url)
        expect_ending_without_motion(page)
        expect(page.get_by_role("link", name="もう少し体験する", exact=True)).to_be_enabled()


def check_read_only_storage(browser, url, authenticated):
    with browser.new_context(viewport=MOBILE, storage_state=authenticated) as context:
        context.add_init_script("""
          const originalSetItem = Storage.prototype.setItem;
          Storage.prototype.setItem = function(key, value) {
            if (this === localStorage && key.startsWith('trial-narration/ending/')) {
              window.testNarrationStorageWriteBlocked = true;
              throw new DOMException('Read-only storage', 'QuotaExceededError');
            }
            return originalSetItem.call(this, key, value);
          };
        """)
        page = context.new_page()
        page.goto(url)
        page.wait_for_function("window.testNarrationStorageWriteBlocked === true")
        expect_ending_without_motion(page)
        expect(page.get_by_role("link", name="もう少し体験する", exact=True)).to_be_enabled()


def check_viewport_settling_and_revisit(browser, url, authenticated):
    with browser.new_context(viewport=MOBILE, storage_state=authenticated,
                             reduced_motion="no-preference") as context:
        context.add_init_script("""
          window.testContractedViewport = true;
          const height = Object.getOwnPropertyDescriptor(VisualViewport.prototype, "height").get;
          Object.defineProperty(visualViewport, "height", {
            get() { return height.call(this) - (window.testContractedViewport ? 270 : 0); }
          });
        """)
        page = context.new_page()
        page.clock.install()
        page.goto(url)
        ending = page.locator(ENDING)
        page.locator("#trial-found-record").scroll_into_view_if_needed()
        page.clock.run_for(700)
        expect(ending).to_have_attribute(STATE, "waiting")
        expect(ending.locator('[data-trial-line="opening"]')).to_have_css("visibility", "hidden")
        page.evaluate("""() => {
          window.testContractedViewport = false;
          visualViewport.dispatchEvent(new Event("resize"));
        }""")
        expect(ending).to_have_attribute(PHASE, "lead", timeout=8000)
        page.reload()
        expect_ending_without_motion(page)
        expect(page.get_by_role("link", name="もう少し体験する", exact=True)).to_be_enabled()


def check_zoom(browser, url, authenticated):
    with browser.new_context(viewport={"width": 320, "height": 568}, storage_state=authenticated,
                             reduced_motion="reduce") as context:
        page = context.new_page()
        page.goto(url)
        page.evaluate("document.documentElement.style.fontSize = '200%'")
        layout = page.evaluate("""() => ({ width: document.documentElement.scrollWidth, viewport: innerWidth,
            beyond: [...document.querySelectorAll('body *')].map(element => ({
                tag: element.tagName, classes: element.getAttribute('class'),
                right: element.getBoundingClientRect().right
            })).filter(box => box.right > innerWidth).sort((a, b) => b.right - a.right).slice(0, 5)
        })""")
        assert layout["width"] <= layout["viewport"], layout
        expect_ending_without_motion(page)
        player = open_player(page)
        player.get_by_role("button", name="スキップ", exact=True).click()
        for scene in ("plant", "party"):
            if scene == "party":
                page.get_by_role("link", name="忘年会のお知らせを見る", exact=True).click()
            story = page.locator(f'main.trial-epilogue[data-scene="{scene}"]')
            expect(story.locator("[data-trial-line]").last).to_have_css("opacity", "1")
            expect(story).not_to_have_attribute(STATE, re.compile(".+"))
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), scene


if __name__ == "__main__":
    with sync_playwright() as playwright, playwright.chromium.launch() as browser:
        saved_url, results_url, authenticated = check_first_run(browser)
        check_epilogue(browser, results_url, authenticated)
        check_no_automatic_search(browser, saved_url, authenticated)
        check_other_motion_preferences(browser, results_url, authenticated)
        check_viewport_cancellation(browser, results_url, authenticated)
        check_read_only_storage(browser, results_url, authenticated)
        check_viewport_settling_and_revisit(browser, results_url, authenticated)
        check_zoom(browser, results_url, authenticated)
        check_video_skip(browser, results_url, authenticated)
        check_video_failure(browser, results_url, authenticated)
        with playwright.chromium.launch(channel="chrome") as chrome:
            check_video_playback(chrome, saved_url, results_url, authenticated)
