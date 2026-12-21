"""Exercise the optional private trial guidance with normal browser navigation."""

import argparse
import re
from datetime import datetime, timedelta, timezone

from playwright.sync_api import expect, sync_playwright

from guided_trial import ANSWER, register
from keyboard_viewport import MOCK_VIEWPORT, NORMAL_TEAM, frame, seed_accounts
from personal_invitations import sign_in
from trial_video import MEDIA_RESOURCE, PLANT, open_player


STEP = "[data-trial-guide-step]"
BUBBLE = "[data-trial-guide-bubble]"
ACTIVE = f"{STEP}[data-trial-guide-visible] {BUBBLE}"
TOGGLE = "[data-trial-guide-toggle]"
CAPTIONS = {
    "ring-search": "まずはここをタップ！",
    "ring-answer": "7個そろった理由は？",
    "ring-polish": "ひとつの答えに！",
    "ring-replies": "今度はあなたの番！",
    "practice-example": "入力例も使えます",
    "practice-save": "この内容で残そう",
    "nao-search": "ナオさんの目線で",
    "trial-video": "もうひとつの物語へ",
    "plant-party": "ナオさんからお誘いです",
}


def browser_context(browser, *, width=390, height=844, reduced_motion="reduce", **options):
    mobile = width < 500
    return browser.new_context(
        viewport={"width": width, "height": height}, is_mobile=mobile, has_touch=mobile,
        service_workers="block", reduced_motion=reduced_motion, **options,
    )


def ring_search(page):
    return page.get_by_role("link", name="「リング」で探してみる", exact=True)


def start_trial(page):
    register(page)
    page.get_by_role("button", name="まずは体験してみる", exact=True).click()
    expect(page.get_by_role("heading", name="体験チームへようこそ！", exact=True)).to_be_visible()
    return page.url


def wait_for_ring_results(page):
    expect(page.locator("#q")).to_have_value("リング")
    expect(page.locator("[data-record-search-landing]").first).to_be_focused()


def check_guide(page, key, action):
    page.wait_for_function("""key => !document.documentElement.hasAttribute("data-turbo-preview") &&
      Boolean(document.querySelector("[data-trial-guide-step='" + key + "']"))""", arg=key)
    if key == "ring-answer":
        wait_for_ring_results(page)
    frame(page)
    action.wait_for(state="visible")
    action.evaluate("""action => {
      const bubble = action.closest("[data-trial-guide-step]").querySelector("[data-trial-guide-bubble]");
      const viewport = window.visualViewport;
      const top = Math.min(action.getBoundingClientRect().top, bubble.getBoundingClientRect().top);
      const bottom = Math.max(action.getBoundingClientRect().bottom, bubble.getBoundingClientRect().bottom);
      if (top < viewport.offsetTop + 16 || bottom > viewport.offsetTop + viewport.height - 16) {
        const offset = (top + bottom) / 2 - (viewport.offsetTop + viewport.height / 2);
        window.scrollBy({top: offset, behavior: "instant"});
      }
    }""")
    step = page.locator(f'[data-trial-guide-step="{key}"][data-trial-guide-visible]')
    bubble = step.locator(BUBBLE)
    try:
        expect(bubble).to_be_visible(timeout=15_000)
    except AssertionError as error:
        geometry = action.evaluate("""action => {
          const wrapper = action.closest("[data-trial-guide-step]");
          const bubble = wrapper.querySelector("[data-trial-guide-bubble]");
          const viewport = window.visualViewport;
          const rect = element => {
            const { left, top, width, height } = element.getBoundingClientRect();
            return [left, top, width, height];
          };
          return {action: rect(action), bubble: rect(bubble), scroll: scrollY,
            viewport: [viewport.offsetLeft, viewport.offsetTop, viewport.width, viewport.height],
            positioning: action.closest('[data-trial-ring-positioning], [data-trial-narration-state]')?.dataset,
            seen: Object.keys(localStorage).filter(key => key.includes("narehub-trial-guide"))
              .map(key => [key.split("/").pop(), localStorage.getItem(key)])};
        }""")
        raise AssertionError(f"{key}: {geometry}") from error
    expect(bubble.get_by_text(CAPTIONS[key], exact=True)).to_be_visible()
    expect(page.locator(ACTIVE)).to_have_count(1)
    bubble_id = bubble.get_attribute("id")
    description = action.get_attribute("aria-describedby")
    assert bubble_id in (description or "").split(), key
    if key == "trial-video":
        assert "trial-epilogue-teaser" in description.split()
    if key == "ring-search":
        expect(bubble.get_by_text("仲間の記録を探してみよう。", exact=True)).to_be_visible()
        first_line = bubble.get_by_text(CAPTIONS[key], exact=True)
        assert first_line.evaluate("line => Number(getComputedStyle(line).fontWeight) >= 700")

    bounds = bubble.evaluate("""bubble => {
      const rect = bubble.getBoundingClientRect();
      const viewport = window.visualViewport;
      return {
        fits: rect.left >= viewport.offsetLeft - 1 && rect.right <= viewport.offsetLeft + viewport.width + 1 &&
          rect.top >= viewport.offsetTop - 1 && rect.bottom <= viewport.offsetTop + viewport.height + 1,
        bubble: [rect.left, rect.top, rect.right, rect.bottom],
        viewport: [viewport.offsetLeft, viewport.offsetTop, viewport.width, viewport.height],
        horizontalOverflow: document.documentElement.scrollWidth > innerWidth + 1,
      };
    }""")
    assert bounds["fits"] and not bounds["horizontalOverflow"], (key, bounds)
    gap = action.evaluate("""(action, bubbleId) => {
      const bubble = document.getElementById(bubbleId);
      const contents = action.matches("summary") ? Array.from(action.children)
        .filter(child => child !== bubble && child.getClientRects().length && getComputedStyle(child).visibility === "visible")
        : [action];
      const actionTop = Math.min(...contents.map(child => child.getBoundingClientRect().top));
      return actionTop - bubble.getBoundingClientRect().bottom;
    }""", bubble_id)
    assert 10 <= gap <= 24, (key, gap)
    assert action.evaluate("""action => {
      const rect = action.getBoundingClientRect();
      const hit = document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2);
      return hit && (hit === action || action.contains(hit));
    }"""), f"{key}: the guide covered its action"


def expect_no_delayed_guide(page):
    found = page.evaluate("""selector => new Promise(resolve => {
      let everVisible = Boolean(document.querySelector(selector));
      const observer = new MutationObserver(() => {
        everVisible ||= Boolean(document.querySelector(selector));
      });
      observer.observe(document.body, {subtree: true, childList: true, attributes: true});
      setTimeout(() => {
        observer.disconnect();
        resolve(everVisible);
      }, 1200);
    })""", ACTIVE)
    assert not found, "An obsolete or disabled guide appeared after the page settled"


def open_practice(page, *, guided):
    panel = page.locator(".guided-trial-summary")
    actions = (
        ("ring-search", ring_search(page)),
        ("ring-answer", panel.locator(".guided-trial-example > summary")),
        ("ring-polish", panel.locator(".guided-trial-arrangement > summary")),
        ("ring-replies", panel.get_by_role("link", name="仲間からの返信を見る", exact=True)),
    )
    for key, action in actions:
        if guided:
            check_guide(page, key, action)
        elif key == "ring-answer":
            wait_for_ring_results(page)
        action.click()
    expect(page.get_by_role("heading", name="練習用の相談", exact=True)).to_be_visible()


def check_full_walkthrough(browser):
    with browser_context(browser) as context:
        page = context.new_page()
        start_trial(page)
        open_practice(page, guided=True)
        draft = page.get_by_label("対応結果", exact=True)
        form = page.locator('form[data-controller~="trial-answer"]')
        example = page.get_by_role("button", name="入力例を使う", exact=True)
        save = page.get_by_role("button", name="結果を記録して完結する", exact=True)
        writes = []
        page.on("request", lambda request: writes.append(request)
                if request.method == "POST" and re.search(r"/outcome(?:\?|$)", request.url) else None)
        check_guide(page, "practice-example", example)
        page.evaluate("""() => {
          window.exampleInputEvents = 0;
          document.querySelector('[data-trial-answer-target="input"]').addEventListener("input", () => {
            window.exampleInputEvents++;
          });
        }""")
        example.tap()
        expect(draft).to_have_value(ANSWER)
        expect(form).to_have_attribute("data-trial-answer-state", "example-applied")
        assert page.evaluate("window.exampleInputEvents") == 0
        expect(draft).not_to_be_focused()
        assert not writes, "Applying the example unexpectedly saved the draft"
        check_guide(page, "practice-save", save)
        save.tap()
        expect(page.get_by_role("heading", name="あなたの経験が、チームの知識になりました！")).to_be_visible()
        assert len(writes) == 1

        search = page.get_by_role("button", name="ナオさんになって記録を探す", exact=True)
        check_guide(page, "nao-search", search)
        search.tap()
        expect(page.get_by_role("heading", name="あなたの記録が見つかりました！")).to_be_visible()
        more = page.get_by_role("link", name="もう少し体験する", exact=True)
        check_guide(page, "trial-video", more)
        for choice in ("自分のチームを作る", "招待されたチームに参加する"):
            assert page.get_by_role("link", name=choice, exact=True).evaluate(
                """link => !link.hasAttribute('data-trial-guide-control') &&
                  !link.getAttribute('aria-describedby')?.includes('trial-guide-')"""
            )
        results_url = page.url
        page.route(MEDIA_RESOURCE, lambda route: route.abort())
        player = open_player(page, touch=True)
        player.get_by_role("button", name="スキップ", exact=True).tap()
        expect(page.locator(PLANT)).to_be_visible()

        party = page.get_by_role("link", name="忘年会のお知らせを見る", exact=True)
        check_guide(page, "plant-party", party)
        party.tap()
        expect(page.locator('main.trial-epilogue[data-scene="party"]')).to_be_visible()
        expect(page.locator(STEP)).to_have_count(0)
        expect(page.locator(ACTIVE)).to_have_count(0)
        page.go_back()
        expect(page.locator(PLANT)).to_be_visible()
        expect_no_delayed_guide(page)
        page.go_back()
        expect(page).to_have_url(results_url)
        expect(player).to_be_hidden()
        expect(page.locator(ACTIVE)).to_have_count(0)
        page.reload()
        expect(more).to_be_visible()
        expect_no_delayed_guide(page)
        page.go_forward()
        expect(page.locator(PLANT)).to_be_visible()
        expect(page.locator(ACTIVE)).to_have_count(0)


def check_manual_input(browser):
    with browser_context(browser) as context:
        context.add_init_script(MOCK_VIEWPORT)
        page = context.new_page()
        start_trial(page)
        open_practice(page, guided=False)
        form = page.locator('form[data-controller~="trial-answer"]')
        draft = page.get_by_label("対応結果", exact=True)
        example = page.get_by_role("button", name="入力例を使う", exact=True)
        check_guide(page, "practice-example", example)
        draft.tap()
        page.evaluate("setKeyboardViewport(230, 55)")
        draft.dispatch_event("compositionstart", {"data": "姿勢"})
        draft.evaluate("""draft => {
          draft.value = "姿勢を確認しました。";
          draft.dispatchEvent(new InputEvent("input", {bubbles: true, isComposing: true}));
        }""")
        draft.dispatch_event("keydown", {"key": "Enter", "bubbles": True, "isComposing": True})
        frame(page)
        expect(draft).to_be_focused()
        expect(form).to_have_attribute("data-trial-answer-state", "empty")
        expect(page.locator(ACTIVE)).to_have_count(0)
        draft.dispatch_event("compositionend", {"data": "姿勢を確認しました。"})
        expect(draft).to_have_value("姿勢を確認しました。")
        expect(form).to_have_attribute("data-trial-answer-state", "ready")
        expect(example).to_be_disabled()
        expect(page.locator(ACTIVE)).to_have_count(0)
        draft.blur()
        page.evaluate("setKeyboardViewport()")
        save = page.get_by_role("button", name="結果を記録して完結する", exact=True)
        check_guide(page, "practice-save", save)
        expect(draft).to_have_value("姿勢を確認しました。")


def check_restored_draft(browser):
    with browser_context(browser) as context:
        context.add_init_script("""(() => {
          window.draftInputEvents = 0;
          document.addEventListener("input", event => {
            if (event.target.matches('[data-trial-answer-target="input"]')) window.draftInputEvents++;
          }, true);
        })();""")
        page = context.new_page()
        start_trial(page)
        open_practice(page, guided=False)
        form = page.locator('form[data-controller~="trial-answer"]')
        draft = page.get_by_label("対応結果", exact=True)
        text = "最初の姿勢を確認しました。\n次は支えを調整します。"
        form.evaluate("(form, text) => sessionStorage.setItem(form.dataset.trialAnswerKeyValue, text)", text)
        page.reload()
        expect(draft).to_have_value(text)
        expect(form).to_have_attribute("data-trial-answer-state", "ready")
        assert page.evaluate("window.draftInputEvents") == 0
        save = page.get_by_role("button", name="結果を記録して完結する", exact=True)
        check_guide(page, "practice-save", save)


def check_single_example_scroll(browser):
    with browser_context(browser, height=540) as context:
        page = context.new_page()
        start_trial(page)
        open_practice(page, guided=False)
        page.emulate_media(reduced_motion="no-preference")
        draft = page.get_by_label("対応結果", exact=True)
        draft.evaluate("""field => {
          const viewport = window.visualViewport;
          const form = field.form;
          const example = form.querySelector('[data-trial-answer-target="button"]');
          const save = form.querySelector('[data-trial-answer-target="submit"]');
          const belowEditor = save.getBoundingClientRect().bottom - field.getBoundingClientRect().bottom;
          // Leave the submit just below the viewport when revealResult aligns the editor.
          field.style.height = viewport.height - 24 - belowEditor + 44 + "px";
          window.scrollBy({top: example.getBoundingClientRect().top - viewport.offsetTop - 48, behavior: "instant"});
          window.answerScrollCalls = [];
          for (const method of ["scrollBy", "scrollTo"]) {
            const scroll = window[method].bind(window);
            window[method] = (...args) => {
              window.answerScrollCalls.push(method);
              scroll(...args);
            };
          }
        }""")
        page.get_by_role("button", name="入力例を使う", exact=True).tap()
        expect(draft).to_have_value(ANSWER)
        clipped = page.get_by_role("button", name="結果を記録して完結する", exact=True).evaluate("""save => {
          const viewport = window.visualViewport;
          return save.getBoundingClientRect().bottom - viewport.offsetTop - viewport.height;
        }""")
        assert 0 < clipped < 70, clipped
        expect_no_delayed_guide(page)
        assert page.evaluate("window.answerScrollCalls") == ["scrollBy"]


def check_nearby_motion(browser, trial_url, authenticated):
    for interrupt in (False, True):
        with browser.new_context(viewport={"width": 390, "height": 240},
                                 reduced_motion="reduce", storage_state=authenticated,
                                 service_workers="block") as context:
            page = context.new_page()
            page.goto(trial_url)
            expect(page.locator(TOGGLE)).to_have_attribute("aria-pressed", "true")
            action = ring_search(page)
            height = action.evaluate("action => Math.floor(action.getBoundingClientRect().bottom) - 24")
            page.set_viewport_size({"width": 390, "height": height})
            frame(page)
            starting_scroll = page.evaluate("scrollY")
            required_scroll = action.evaluate("""action => action.getBoundingClientRect().bottom -
                (visualViewport.offsetTop + visualViewport.height - 12)""")
            assert 26 <= required_scroll <= 52, required_scroll
            expect(page.locator(ACTIVE)).to_have_count(0)
            page.emulate_media(reduced_motion="no-preference")
            if not interrupt:
                expect(page.locator(ACTIVE)).to_be_visible(timeout=6_000)
                moved = page.evaluate("scrollY") - starting_scroll
                assert abs(moved - required_scroll) <= 3, (required_scroll, moved)
            else:
                page.mouse.move(20, 180)
                page.mouse.wheel(0, 8)
                page.wait_for_function("previous => scrollY > previous", arg=starting_scroll)
                frame(page)
                manual_scroll = page.evaluate("scrollY")
                assert 0 < manual_scroll - starting_scroll < required_scroll
                final_scroll = page.evaluate("new Promise(resolve => setTimeout(() => resolve(scrollY), 2700))")
                assert abs(final_scroll - manual_scroll) <= 2, (manual_scroll, final_scroll)
                expect(page.locator(ACTIVE)).to_have_count(0)


def check_layout_and_preferences(browser, *, narrow=False):
    with browser_context(browser) as context:
        page = context.new_page()
        trial_url = start_trial(page)
        authenticated = {"cookies": context.cookies(), "origins": []}

    sizes = ((320, 568, 100), (440, 900, 100), (768, 1024, 100), (1280, 860, 100), (390, 844, 150))
    for width, height, zoom in sizes[:1] if narrow else sizes:
        with browser_context(browser, width=width, height=height, storage_state=authenticated) as context:
            page = context.new_page()
            page.goto(trial_url)
            if zoom != 100:
                page.evaluate("zoom => document.documentElement.style.fontSize = zoom + '%'", zoom)
            check_guide(page, "ring-search", ring_search(page))
            ring_search(page).click()
            check_guide(page, "ring-answer", page.locator(".guided-trial-example > summary"))
        print(f"Trial guide layout passed at {width}px and {zoom}% text", flush=True)
    if narrow:
        return

    with browser_context(browser, storage_state=authenticated, reduced_motion="no-preference") as context:
        page = context.new_page()
        page.add_init_script("""(() => {
          window.trialGuideNarration = { played: false, overlapped: false };
          document.addEventListener("DOMContentLoaded", () => {
            const welcome = document.querySelector('[data-trial-narration-key-value^="welcome/"]');
            const observer = new MutationObserver(() => {
              const state = welcome?.dataset.trialNarrationState;
              window.trialGuideNarration.played ||= state === "playing";
              window.trialGuideNarration.overlapped ||= ["waiting", "playing"].includes(state) &&
                Boolean(document.querySelector('[data-trial-guide-visible] [data-trial-guide-bubble]'));
            });
            observer.observe(document.body, {subtree: true, attributes: true});
          }, {once: true});
        })();""")
        page.goto(trial_url)
        check_guide(page, "ring-search", ring_search(page))
        assert page.evaluate("window.trialGuideNarration") == {"played": True, "overlapped": False}

    with browser_context(browser, storage_state=authenticated) as context:
        page = context.new_page()
        page.goto(trial_url)
        toggle = page.locator(TOGGLE)
        expect(toggle).to_have_attribute("aria-pressed", "true")
        toggle.click()
        expect(toggle).to_have_attribute("aria-pressed", "false")
        expect(page.locator(ACTIVE)).to_have_count(0)
        page.reload()
        expect(toggle).to_have_attribute("aria-pressed", "false")
        ring_search(page).tap()
        wait_for_ring_results(page)
        details = page.locator(".guided-trial-example > summary")
        expect(details).to_be_visible()
        expect_no_delayed_guide(page)
        page.go_back()
        expect(toggle).to_have_attribute("aria-pressed", "false")
        page.go_forward()
        expect(details).to_be_visible()
        expect(toggle).to_have_attribute("aria-pressed", "false")
        expect(page.locator(ACTIVE)).to_have_count(0)
        page.reload()
        expect(toggle).to_have_attribute("aria-pressed", "false")
        toggle.click()
        expect(toggle).to_have_attribute("aria-pressed", "true")
        details.get_by_text("仲間のやりとりを見てみる", exact=True).click()
        expect(page.locator(".guided-trial-example[open]")).to_have_count(1)
        check_guide(page, "ring-polish", page.locator(".guided-trial-arrangement > summary"))

    with browser_context(browser, storage_state=authenticated, java_script_enabled=False) as context:
        page = context.new_page()
        page.goto(trial_url)
        expect(page.locator(TOGGLE)).not_to_be_visible()
        expect(page.locator(ACTIVE)).to_have_count(0)
        ring_search(page).click()
        details = page.locator(".guided-trial-example > summary")
        details.click()
        expect(page.locator(".guided-trial-arrangement > summary")).to_be_visible()

    with browser_context(browser, storage_state=authenticated) as context:
        page = context.new_page()
        clock_start = datetime.now(timezone.utc)
        page.clock.install(time=clock_start)
        page.clock.pause_at(clock_start + timedelta(minutes=1))
        page.goto(trial_url)
        page.clock.run_for(500)
        expect(page.locator(ACTIVE)).to_have_count(0)
        page.evaluate("window.scrollTo({top: 1600, behavior: 'instant'})")
        page.clock.run_for(160)
        before = page.evaluate("scrollY")
        assert before > 700, before
        page.clock.run_for(1500)
        assert abs(page.evaluate("scrollY") - before) <= 1, "The guide pulled the viewport back after manual scrolling"
        expect(page.locator(ACTIVE)).to_have_count(0)

    check_nearby_motion(browser, trial_url, authenticated)


def check_denied_storage(browser):
    with browser_context(browser) as context:
        page = context.new_page()
        trial_url = start_trial(page)
        authenticated = {"cookies": context.cookies(), "origins": []}

    with browser_context(browser, storage_state=authenticated) as context:
        context.add_init_script("""for (const name of ["localStorage", "sessionStorage"]) {
          Object.defineProperty(window, name, {get() { throw new DOMException("Storage blocked", "SecurityError"); }});
        }""")
        page = context.new_page()
        page.goto(trial_url)
        expect(page.locator(TOGGLE)).not_to_be_visible()
        expect_no_delayed_guide(page)
        ring_search(page).tap()
        wait_for_ring_results(page)
        page.locator(".guided-trial-example > summary").tap()
        expect(page.locator(".guided-trial-arrangement > summary")).to_be_visible()
        expect(page.locator(ACTIVE)).to_have_count(0)


def check_ordinary_team(browser):
    email, _, password = seed_accounts()
    with browser_context(browser) as context:
        page = context.new_page()
        sign_in(page, email, password)
        page.get_by_role("link", name=NORMAL_TEAM, exact=True).tap()
        expect(page.get_by_role("heading", name="チームの記録", exact=True)).to_be_visible()
        expect(page.locator(TOGGLE)).not_to_be_visible()
        expect(page.locator(STEP)).to_have_count(0)
        expect(page.locator(ACTIVE)).to_have_count(0)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--browser", choices=("chromium", "webkit"), default="chromium")
    parser.add_argument("--check", choices=("all", "walkthrough", "layout", "narrow"), default="all")
    args = parser.parse_args()
    with sync_playwright() as playwright, getattr(playwright, args.browser).launch() as browser:
        if args.check in ("all", "walkthrough"):
            check_full_walkthrough(browser)
            check_manual_input(browser)
            check_restored_draft(browser)
            check_single_example_scroll(browser)
        if args.check in ("all", "layout"):
            check_layout_and_preferences(browser)
            check_ordinary_team(browser)
        if args.check == "all":
            check_denied_storage(browser)
        if args.check == "narrow":
            check_layout_and_preferences(browser, narrow=True)
        print(f"{args.browser}: optional trial guide passed", flush=True)
