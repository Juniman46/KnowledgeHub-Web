"""Check the opt-in trial player with and without real media playback."""

import re
from pathlib import Path
from urllib.parse import urljoin, urlsplit

from playwright.sync_api import expect

from personal_invitations import ORIGIN


PLAYER = "dialog.trial-video-dialog"
VIDEO = '[data-trial-video-target="video"]'
PLANT = 'main.trial-epilogue[data-scene="plant"]'
MEDIA_PATH = "/trial_epilogue_video"
VIDEO_FILE = Path(__file__).resolve().parents[2] / "app/media/narehub-epilogue.mp4"


def is_video_request(request):
    return urlsplit(request.url).path.endswith(MEDIA_PATH)


def video_requests(page):
    requests = []
    page.on("request", lambda request: requests.append(request) if is_video_request(request) else None)
    return requests


def continuation(page):
    return page.get_by_role("link", name="もう少し体験する", exact=True)


def open_player(page, *, touch=False, via_keyboard=False):
    link = continuation(page)
    if via_keyboard:
        link.press("Enter")
    elif touch:
        link.tap()
    else:
        link.click()
    player = page.locator(PLAYER)
    expect(player).to_be_visible()
    assert player.evaluate("dialog => dialog.matches(':modal') && dialog.contains(document.activeElement)")
    return player


def check_video_skip(browser, url, authenticated):
    with browser.new_context(storage_state=authenticated, reduced_motion="reduce") as context:
        # Keep play pending so this overlap check does not depend on codecs or network timing.
        context.add_init_script("HTMLMediaElement.prototype.play = () => new Promise(() => {})")
        page = context.new_page()
        pending = []
        page.route(f"**{MEDIA_PATH}", lambda route: pending.append(route))
        page.goto(url)
        plant_url = urljoin(page.url, continuation(page).get_attribute("href"))
        navigation_requests = []
        page.on("request", lambda request: navigation_requests.append(request) if request.url == plant_url else None)
        page.evaluate("""plantUrl => {
            document.addEventListener("turbo:before-visit", event => {
                if (String(event.detail.url) !== plantUrl) return;
                const key = "test-trial-video-plant-visits";
                const previous = Number(sessionStorage.getItem(key));
                sessionStorage.setItem(key, String(previous + 1));
            });
        }""", plant_url)
        player = open_player(page, via_keyboard=True)
        expect(page).to_have_url(url)
        expect(page.locator(PLANT)).to_have_count(0)
        player.get_by_role("button", name="スキップ", exact=True).evaluate("""button => {
            const video = button.closest("dialog").querySelector("video");
            Object.defineProperty(video, "ended", { value: true });
            button.click();
            video.dispatchEvent(new Event("ended"));
            button.click();
        }""")
        expect(page).to_have_url(plant_url)
        expect(page.locator(PLANT)).to_be_visible()
        assert len(navigation_requests) == 1
        assert page.evaluate('sessionStorage.getItem("test-trial-video-plant-visits")') == "1"
        page.unroute_all(behavior="ignoreErrors")


def check_video_failure(browser, url, authenticated):
    for failure in ("network", "autoplay-policy"):
        with browser.new_context(viewport={"width": 320, "height": 568}, is_mobile=True, has_touch=True,
                                 storage_state=authenticated, reduced_motion="reduce",
                                 service_workers="block") as context:
            if failure == "autoplay-policy":
                context.add_init_script("""
                    window.testTrialVideoPlayAttempts = 0;
                    HTMLMediaElement.prototype.play = () => {
                        if (++window.testTrialVideoPlayAttempts === 1) {
                            return Promise.reject(new DOMException("Blocked by browser policy", "NotAllowedError"));
                        }
                        return new Promise(() => {});
                    };
                """)
            page = context.new_page()
            if failure == "network":
                page.route(f"**{MEDIA_PATH}", lambda route: route.abort())
            else:
                # Keep this separate from the network failure so the first error is play() rejection.
                page.clock.install()
                page.route(f"**{MEDIA_PATH}", lambda route: None)
            page.goto(url)
            plant_url = urljoin(page.url, continuation(page).get_attribute("href"))
            player = open_player(page)
            retry = player.get_by_role("button", name="消音で再試行", exact=True)
            expect(retry).to_be_visible()
            expect(page).to_have_url(url)
            if failure == "autoplay-policy":
                retry.click()
                assert page.evaluate("window.testTrialVideoPlayAttempts") == 2
                status = player.get_by_role("status")
                expect(retry).to_be_hidden()
                expect(status).to_contain_text(re.compile("読み込|再開"))
                page.clock.run_for(8_000)
                expect(retry).to_be_visible()
                expect(status).to_contain_text("時間")
                expect(page).to_have_url(url)
                player.get_by_role("button", name="スキップ", exact=True).click()
            else:
                player.get_by_role("link", name="投稿を見る", exact=True).click()
            expect(page).to_have_url(plant_url)
            expect(page.locator(PLANT)).to_be_visible()
            page.unroute_all(behavior="ignoreErrors")

    check_waiting_lifecycle(browser, url, authenticated)


def check_waiting_lifecycle(browser, url, authenticated):
    with browser.new_context(storage_state=authenticated, reduced_motion="reduce") as context:
        context.add_init_script("""
            window.testTrialVideoRejects = [];
            HTMLMediaElement.prototype.play = () => new Promise((resolve, reject) => {
                window.testTrialVideoRejects.push(reject);
            });
        """)
        page = context.new_page()
        page.clock.install()
        page.route(f"**{MEDIA_PATH}", lambda route: None)
        page.goto(url)
        player = open_player(page)
        status = player.get_by_role("status")
        wait_button = player.get_by_role("button", name="待機を中止", exact=True)
        expect(status).to_have_text("動画を読み込んでいます…")
        page.clock.run_for(4_500)
        wait_button.click()
        expect(status).to_be_hidden()
        player.get_by_role("button", name="再開", exact=True).click()
        expect(status).to_have_text("再開しています…")
        page.evaluate("window.testTrialVideoRejects[0](new DOMException('Old playback request', 'AbortError'))")
        page.clock.run_for(4_000)
        expect(status).to_have_text("再開しています…")
        expect(wait_button).to_be_enabled()

        player.get_by_role("button", name="閉じる", exact=True).click()
        expect(player).to_be_hidden()
        expect(continuation(page)).to_be_focused()
        assert player.locator(VIDEO).evaluate("video => video.muted && video.paused && !video.hasAttribute('src')")
        open_player(page)
        page.evaluate("window.testTrialVideoRejects[1](new DOMException('Closed playback request', 'AbortError'))")
        expect(status).to_have_text("動画を読み込んでいます…")
        page.clock.run_for(8_000)
        expect(player.get_by_role("button", name="消音で再試行", exact=True)).to_be_enabled()
        expect(status).to_have_text("読み込みに時間がかかっています。")
        page.unroute_all(behavior="ignoreErrors")


def check_player_layout(page, player):
    video = player.locator(VIDEO)
    assert video.evaluate("video => getComputedStyle(video).objectFit") in ("contain", "scale-down")
    for width, height in ((320, 568), (390, 844), (430, 740), (844, 390), (1280, 800)):
        page.set_viewport_size({"width": width, "height": height})
        expect(player).to_be_in_viewport(ratio=0.95)
        expect(video).to_be_in_viewport(ratio=0.95)
        assert player.evaluate("dialog => dialog.scrollWidth <= dialog.clientWidth + 1"), (width, height)
        for label in ("閉じる", "音を出す", "再開", "スキップ"):
            button = player.get_by_role("button", name=label, exact=True)
            expect(button).to_be_in_viewport(ratio=0.95)
            box = button.bounding_box()
            assert box["width"] >= 44 and box["height"] >= 44, (width, height, label, box)

    page.set_viewport_size({"width": 320, "height": 568})
    page.evaluate("document.documentElement.style.fontSize = '200%'")
    assert player.evaluate("dialog => dialog.scrollWidth <= dialog.clientWidth + 1")
    for label in ("閉じる", "音を出す", "再開", "スキップ"):
        button = player.get_by_role("button", name=label, exact=True)
        button.scroll_into_view_if_needed()
        expect(button).to_be_in_viewport(ratio=0.95)
    page.evaluate("document.documentElement.style.fontSize = ''")
    page.set_viewport_size({"width": 390, "height": 844})


def check_sound_confirmation(page, player, video):
    confirmation = page.locator("dialog.trial-video-confirmation")
    cancel = confirmation.get_by_role("button", name="消音のまま", exact=True)
    confirm = confirmation.get_by_role("button", name="確認して音を出す", exact=True)

    def request_sound():
        player.get_by_role("button", name="音を出す", exact=True).tap()
        expect(confirmation).to_be_visible()
        assert confirmation.evaluate("dialog => dialog.matches(':modal')")
        expect(cancel).to_be_focused()
        assert video.evaluate("video => video.muted && video.paused")

    request_sound()
    cancel.tap()
    expect(confirmation).to_be_hidden()
    expect(player.get_by_role("button", name="音を出す", exact=True)).to_be_focused()
    expect(video).to_have_js_property("paused", False)
    assert video.evaluate("video => video.muted")

    request_sound()
    confirm.tap()
    expect(confirmation).to_be_hidden()
    expect(player.get_by_role("button", name="消音", exact=True)).to_be_focused()
    expect(video).to_have_js_property("paused", False)
    assert video.evaluate("video => !video.muted")
    player.get_by_role("button", name="消音", exact=True).tap()
    assert video.evaluate("video => video.muted && !video.paused")

    player.get_by_role("button", name="一時停止", exact=True).tap()
    assert video.evaluate("video => video.paused")
    request_sound()
    page.keyboard.press("Escape")
    expect(confirmation).to_be_hidden()
    expect(player).to_be_visible()
    assert video.evaluate("video => video.muted && video.paused")

    request_sound()
    confirm.tap()
    expect(confirmation).to_be_hidden()
    assert video.evaluate("video => !video.muted && video.paused")
    player.get_by_role("button", name="消音", exact=True).tap()
    assert video.evaluate("video => video.muted && video.paused")

    player.get_by_role("button", name="再開", exact=True).tap()
    expect(video).to_have_js_property("paused", False)
    request_sound()
    page.evaluate("""() => {
        Object.defineProperty(document, 'hidden', { configurable: true, value: true });
        document.dispatchEvent(new Event('visibilitychange'));
    }""")
    expect(confirmation).to_be_hidden()
    assert video.evaluate("video => video.muted && video.paused")
    page.evaluate("""() => {
        delete document.hidden;
        document.dispatchEvent(new Event('visibilitychange'));
    }""")
    expect(confirmation).to_be_hidden()
    expect(player.get_by_role("button", name="再開", exact=True)).to_be_enabled()
    assert video.evaluate("video => video.muted && video.paused")


def check_video_playback(browser, saved_url, results_url, authenticated):
    with browser.new_context(viewport={"width": 390, "height": 844}, is_mobile=True, has_touch=True,
                             storage_state=authenticated, reduced_motion="reduce",
                             service_workers="block") as context:
        page = context.new_page()
        media_requests = video_requests(page)
        page.goto(saved_url)
        page.goto(results_url)
        assert media_requests == []
        with page.expect_response(lambda response: is_video_request(response.request)) as received:
            player = open_player(page, touch=True)
        response = received.value
        assert response.url.startswith(f"{ORIGIN}/")
        if browser.browser_type.name == "webkit" and response.status == 0:
            # WebKit's media pipeline can report an opaque response to Playwright.
            # Probe HTTP Range separately with the same authenticated cookie jar.
            response = context.request.get(response.url, headers={"Range": "bytes=0-15"})
        assert response.status == 206, response.status
        assert response.headers["content-type"] == "video/mp4"
        assert response.headers["content-range"].endswith(f"/{VIDEO_FILE.stat().st_size}")
        video = player.locator(VIDEO)
        page.wait_for_function("""selector => {
            const video = document.querySelector(selector);
            return !video.paused && video.currentTime > 0.15;
        }""", arg=VIDEO)
        media = video.evaluate("""video => ({
            inline: video.playsInline, muted: video.muted, width: video.videoWidth,
            height: video.videoHeight, duration: video.duration
        })""")
        assert media["inline"] and media["muted"], media
        assert (media["width"], media["height"]) == (1080, 1920), media
        assert 44.9 <= media["duration"] <= 45.1, media
        expect(page).to_have_url(results_url)
        # Check the mute property without playing any audible output.
        video.evaluate("video => video.volume = 0")
        check_sound_confirmation(page, player, video)
        check_player_layout(page, player)
        paused_at = video.evaluate("video => video.currentTime")
        player.get_by_role("button", name="再開", exact=True).tap()
        page.wait_for_function("""([selector, before]) => {
            const video = document.querySelector(selector);
            return !video.paused && video.currentTime > before + 0.1;
        }""", arg=[VIDEO, paused_at])
        page.keyboard.press("Escape")
        expect(player).not_to_be_visible()
        expect(continuation(page)).to_be_focused()
        assert video.evaluate("video => video.paused && !video.getAttribute('src')")
        video.evaluate('video => video.dispatchEvent(new Event("ended"))')
        expect(page).to_have_url(results_url)

        open_player(page, touch=True)
        record_departure = """selector => {
            const video = document.querySelector(selector);
            addEventListener("pagehide", () => {
                sessionStorage.setItem("test-trial-video-paused-on-leaving", String(video.paused));
            }, { once: true });
        }"""
        page.wait_for_function("selector => !document.querySelector(selector).paused", arg=VIDEO)
        page.evaluate(record_departure, VIDEO)
        page.go_back()
        expect(page).to_have_url(saved_url)
        assert page.evaluate('sessionStorage.getItem("test-trial-video-paused-on-leaving")') == "true"
        media_count = len(media_requests)
        page.go_forward()
        expect(page).to_have_url(results_url)
        expect(player).not_to_be_visible()
        assert len(media_requests) == media_count

        plant_url = urljoin(page.url, continuation(page).get_attribute("href"))
        open_player(page, touch=True)
        page.wait_for_function("selector => document.querySelector(selector).currentTime > 0.15", arg=VIDEO)
        # Seek close to the end, then let the actual media pipeline emit its native ended event.
        video.evaluate("""video => {
            video.addEventListener("ended", event => {
                if (event.isTrusted) sessionStorage.setItem("test-trial-video-ended-natively", "yes");
            }, { capture: true, once: true });
            video.currentTime = video.duration - 0.4;
        }""")
        expect(page).to_have_url(plant_url)
        assert page.evaluate('sessionStorage.getItem("test-trial-video-ended-natively")') == "yes"
        plant = page.locator(PLANT)
        expect(plant).to_be_visible()
        photo = plant.get_by_role("img", name="スタジオの入り口に飾った、白い鉢のモンステラ")
        photo.evaluate("img => img.decode()")
        expect(plant.locator(".trial-epilogue-body p")).to_contain_text("今日も二人のお客様から")
        expect(plant).to_contain_text("毎朝、葉っぱ拭いてる")
