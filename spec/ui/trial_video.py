"""Check the opt-in trial player with and without real media playback."""

import re
from pathlib import Path
from urllib.parse import parse_qs, urljoin, urlsplit

from playwright.sync_api import expect

from personal_invitations import ORIGIN


PLAYER = "dialog.trial-video-dialog"
VIDEO = '[data-trial-video-target="video"]'
PLANT = 'main.trial-epilogue[data-scene="plant"]'
MEDIA_PATH = "/trial_epilogue_video"
MEDIA_RESOURCE = re.compile(rf"{MEDIA_PATH}(?:\?.*)?$")
VIDEO_FILE = Path(__file__).resolve().parents[2] / "app/media/narehub-epilogue-720p.mp4"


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
        page.route(MEDIA_RESOURCE, lambda route: pending.append(route))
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
                page.route(MEDIA_RESOURCE, lambda route: route.abort())
            else:
                # Keep this separate from the network failure so the first error is play() rejection.
                page.clock.install()
                page.route(MEDIA_RESOURCE, lambda route: None)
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
    check_frame_failures(browser, url, authenticated)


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
        page.route(MEDIA_RESOURCE, lambda route: None)
        page.goto(url)
        player = open_player(page)
        status = player.get_by_role("status")
        expect(player.locator(VIDEO)).to_have_css("opacity", "1")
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


def simulate_video_frames(context):
    """Keep the media clock independent of delivered frames without using a system decoder."""
    context.add_init_script("""
        const videoPrototype = HTMLVideoElement.prototype;
        const duration = 45;
        const callbacks = new Map();
        const media = { time: 0, paused: true, ended: false, deliveredFrames: 0 };
        const controls = { deliverFrames: true, endedEvents: 0 };
        let video;
        let nextCallback = 0;
        window.testTrialVideoFrames = controls;

        Object.defineProperties(videoPrototype, {
            currentTime: { configurable: true, get: () => media.time, set: value => { media.time = value; } },
            duration: { configurable: true, get: () => duration },
            paused: { configurable: true, get: () => media.paused },
            ended: { configurable: true, get: () => media.ended },
            readyState: { configurable: true, get: () => HTMLMediaElement.HAVE_ENOUGH_DATA },
            videoWidth: { configurable: true, get: () => 720 },
            videoHeight: { configurable: true, get: () => 1280 }
        });
        videoPrototype.load = () => {
            media.time = 0;
            media.paused = true;
            media.ended = false;
        };
        videoPrototype.play = function () {
            video = this;
            media.paused = false;
            media.ended = false;
            queueMicrotask(() => {
                this.dispatchEvent(new Event("loadeddata"));
                this.dispatchEvent(new Event("playing"));
            });
            return Promise.resolve();
        };
        videoPrototype.pause = function () {
            if (media.paused) return;
            media.paused = true;
            queueMicrotask(() => this.dispatchEvent(new Event("pause")));
        };
        videoPrototype.requestVideoFrameCallback = callback => {
            callbacks.set(++nextCallback, callback);
            return nextCallback;
        };
        videoPrototype.cancelVideoFrameCallback = id => callbacks.delete(id);
        videoPrototype.getVideoPlaybackQuality = () => ({
            totalVideoFrames: media.deliveredFrames, droppedVideoFrames: 0
        });

        controls.start = () => setInterval(() => {
            if (!video || media.paused) return;
            media.time = Math.min(duration, media.time + 0.1);
            if (controls.deliverFrames) {
                const metadata = {
                    mediaTime: media.time, presentedFrames: ++media.deliveredFrames,
                    width: 720, height: 1280
                };
                for (const [id, callback] of Array.from(callbacks)) {
                    if (callbacks.delete(id)) callback(performance.now(), metadata);
                }
            }
            video.dispatchEvent(new Event("timeupdate"));
            if (media.time >= duration) {
                media.ended = true;
                media.paused = true;
                controls.endedEvents += 1;
                video.dispatchEvent(new Event("pause"));
                video.dispatchEvent(new Event("ended"));
            }
        }, 100);
    """)


def check_frame_failures(browser, url, authenticated):
    settings = {
        "viewport": {"width": 390, "height": 844}, "is_mobile": True, "has_touch": True,
        "storage_state": authenticated, "reduced_motion": "reduce", "service_workers": "block"
    }
    for failure in ("continuous", "resume_with_sound", "near_end", "manual", "sound_check"):
        with browser.new_context(**settings) as context:
            simulate_video_frames(context)
            page = context.new_page()
            page.clock.install(time="2026-01-01T00:00:00Z")
            page.clock.pause_at("2026-01-01T00:00:01Z")
            page.route(MEDIA_RESOURCE, lambda route: None)
            page.goto(url)
            page.evaluate("window.testTrialVideoFrames.start()")
            plant_url = urljoin(page.url, continuation(page).get_attribute("href"))
            player = open_player(page, touch=True)
            video = player.locator(VIDEO)
            retry = player.get_by_role("button", name="消音で再試行", exact=True)
            skip = player.get_by_role("button", name="スキップ", exact=True)
            close = player.get_by_role("button", name="閉じる", exact=True)
            page.clock.run_for(500)
            expect(player.get_by_role("button", name="一時停止", exact=True)).to_be_visible()
            assert video.evaluate("video => video.muted && !video.paused")

            if failure == "sound_check":
                confirmation = page.locator("dialog.trial-video-confirmation")
                player.get_by_role("button", name="音を出す", exact=True).tap()
                confirmation.get_by_role("button", name="閉じる", exact=True).tap()
                expect(player).to_be_hidden()
                expect(continuation(page)).to_be_focused()
                expect(page).to_have_url(url)

                open_player(page, touch=True)
                player.get_by_role("button", name="音を出す", exact=True).tap()
                assert video.evaluate("video => video.muted && video.paused")
                page.clock.resume()
                confirmation.get_by_role("button", name="スキップ", exact=True).tap()
                expect(page).to_have_url(plant_url)
                expect(page.locator(PLANT)).to_be_visible()
                page.unroute_all(behavior="ignoreErrors")
                continue

            if failure == "resume_with_sound":
                player.get_by_role("button", name="一時停止", exact=True).tap()
                player.get_by_role("button", name="音を出す", exact=True).tap()
                page.get_by_role("button", name="確認して音を出す", exact=True).tap()
                assert video.evaluate("video => !video.muted && video.paused")
                # A user pause must not age the frame watchdog.
                page.clock.run_for(3_000)
                expect(retry).to_be_hidden()
            elif failure == "near_end":
                video.evaluate("video => { video.currentTime = 43 }")
                page.clock.run_for(200)

            if failure == "manual":
                # The browser may still report decoded frames when Safari's display is blank.
                player.get_by_role("button", name="映像が表示されない", exact=True).tap()
            else:
                page.evaluate("window.testTrialVideoFrames.deliverFrames = false")
                if failure == "resume_with_sound":
                    player.get_by_role("button", name="再開", exact=True).tap()
                before = video.evaluate("video => video.currentTime")
                page.clock.run_for(600)
                after = video.evaluate("video => ({ time: video.currentTime, paused: video.paused })")
                assert not after["paused"] and after["time"] > before, (failure, before, after)
                if failure == "resume_with_sound":
                    assert video.evaluate("video => !video.muted")
                page.clock.run_for(3_200)

            expect(retry).to_be_enabled()
            expect(player.get_by_role("status")).to_contain_text("映像の更新")
            assert video.evaluate("video => video.muted && video.paused")
            expect(page).to_have_url(url)
            expect(page.locator(PLANT)).to_have_count(0)
            expect(skip).to_be_enabled()
            expect(close).to_be_enabled()

            if failure == "continuous":
                close.tap()
                expect(player).to_be_hidden()
                expect(continuation(page)).to_be_focused()
            elif failure == "resume_with_sound":
                page.evaluate("window.testTrialVideoFrames.deliverFrames = true")
                retry.tap()
                page.clock.run_for(700)
                expect(player.get_by_role("button", name="一時停止", exact=True)).to_be_visible()
                assert video.evaluate("video => video.muted && !video.paused")
                expect(page).to_have_url(url)
                close.tap()
                expect(player).to_be_hidden()
            elif failure == "near_end":
                assert page.evaluate("window.testTrialVideoFrames.endedEvents") == 1
                page.clock.resume()
                skip.tap()
                expect(page).to_have_url(plant_url)
                expect(page.locator(PLANT)).to_be_visible()
            else:
                player.get_by_role("button", name="元の画質で再生", exact=True).tap()
                page.clock.run_for(700)
                expect(player.get_by_role("button", name="一時停止", exact=True)).to_be_visible()
                assert video.evaluate("video => video.muted && !video.paused")
                assert urlsplit(video.get_attribute("src")).query == ""
                close.tap()
                expect(player).to_be_hidden()
            page.unroute_all(behavior="ignoreErrors")


def check_player_layout(page, player):
    video = player.locator(VIDEO)
    assert video.evaluate("video => getComputedStyle(video).objectFit") in ("contain", "scale-down")
    controls = ("閉じる", "音を出す", "再開", "映像が表示されない", "スキップ")
    for width, height in ((320, 568), (390, 844), (430, 740), (844, 390), (1280, 800)):
        page.set_viewport_size({"width": width, "height": height})
        expect(player).to_be_in_viewport(ratio=0.95)
        expect(video).to_be_in_viewport(ratio=0.95)
        assert player.evaluate("dialog => dialog.scrollWidth <= dialog.clientWidth + 1"), (width, height)
        for label in controls:
            button = player.get_by_role("button", name=label, exact=True)
            expect(button).to_be_in_viewport(ratio=0.95)
            box = button.bounding_box()
            assert box["width"] >= 44 and box["height"] >= 44, (width, height, label, box)

    page.set_viewport_size({"width": 320, "height": 568})
    page.evaluate("document.documentElement.style.fontSize = '200%'")
    assert player.evaluate("dialog => dialog.scrollWidth <= dialog.clientWidth + 1")
    for label in controls:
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


def check_video_playback(browser, saved_url, results_url, authenticated, *, full_duration=False):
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
        assert parse_qs(urlsplit(response.url).query).get("rendition") == ["compact"]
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
        assert (media["width"], media["height"]) == (720, 1280), media
        assert 44.9 <= media["duration"] <= 45.1, media
        expect(page).to_have_url(results_url)
        # Check the mute property without playing any audible output.
        video.evaluate("video => video.volume = 0")
        check_sound_confirmation(page, player, video)
        check_player_layout(page, player)
        for position in (4, 17, 33):
            video.evaluate("(video, position) => { video.currentTime = position }", position)
            page.wait_for_function("""([selector, position]) => {
                const video = document.querySelector(selector);
                return !video.seeking && Math.abs(video.currentTime - position) < 0.2;
            }""", arg=[VIDEO, position])
            player.get_by_role("button", name="再開", exact=True).tap()
            page.wait_for_function("""([selector, position]) => {
                const video = document.querySelector(selector);
                return !video.paused && video.currentTime > position + 0.1;
            }""", arg=[VIDEO, position])
            player.get_by_role("button", name="一時停止", exact=True).tap()
            expect(video).to_have_js_property("paused", True)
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
        video.evaluate("""(video, fullDuration) => {
            video.addEventListener("ended", event => {
                if (event.isTrusted) sessionStorage.setItem("test-trial-video-ended-natively", "yes");
            }, { capture: true, once: true });
            if (!fullDuration) video.currentTime = video.duration - 0.4;
        }""", full_duration)
        assert video.evaluate("video => video.muted")
        expect(page).to_have_url(plant_url, timeout=55_000 if full_duration else 5_000)
        assert page.evaluate('sessionStorage.getItem("test-trial-video-ended-natively")') == "yes"
        plant = page.locator(PLANT)
        expect(plant).to_be_visible()
        photo = plant.get_by_role("img", name="スタジオの入り口に飾った、白い鉢のモンステラ")
        photo.evaluate("img => img.decode()")
        expect(plant.locator(".trial-epilogue-body p")).to_contain_text("今日も二人のお客様から")
        expect(plant).to_contain_text("毎朝、葉っぱ拭いてる")
