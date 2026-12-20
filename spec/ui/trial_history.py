"""Exercise the full trial and record the browser's HTTP history through epilogue reactions."""

import argparse
import re
from urllib.parse import urljoin, urlsplit

from playwright.sync_api import expect, sync_playwright

from trial_video import PLANT, VIDEO, continuation, open_player


RECORD_PATH = re.compile(r"^/teams/\d+/records(?:/|$)")
PARTY = 'main.trial-epilogue[data-scene="party"]'


class RecordTraffic:
    def __init__(self, page):
        self.requests = []
        self.responses = []
        page.on("request", self.record_request)
        page.on("response", self.record_response)

    def record_request(self, request):
        path = urlsplit(request.url).path
        if RECORD_PATH.match(path):
            self.requests.append((request.method, path))

    def record_response(self, response):
        path = urlsplit(response.url).path
        if RECORD_PATH.match(path):
            self.responses.append((response.request.method, path, response.status))


def finish_video(page, *, natural):
    player = open_player(page, touch=True)
    if natural:
        video = player.locator(VIDEO)
        page.wait_for_function(
            "selector => document.querySelector(selector).currentTime > 0.15", arg=VIDEO
        )
        video.evaluate("""video => {
            video.addEventListener('ended', event => {
                if (event.isTrusted) sessionStorage.setItem('test-trial-history-ended', 'true');
            }, { once: true });
            video.currentTime = video.duration - 0.4;
        }""")
    else:
        player.get_by_role("button", name="スキップ", exact=True).tap()


def expect_likes(plant, post, reply):
    expect(plant.locator(".record-helpful").first.locator(".record-helpful-number")).to_have_text(f"{post}件")
    expect(plant.locator(".trial-epilogue-comment .record-helpful-number")).to_have_text(f"{reply}件")


def like(page, reaction):
    button = reaction.get_by_role("button", name="いいね", exact=True)
    action = button.evaluate("""button => ({
        path: new URL(button.form.action).pathname,
        method: button.form.method,
        override: button.form.querySelector('input[name="_method"]')?.value || null
    })""")
    assert re.fullmatch(r"/teams/\d+/records/\d+/entries/\d+/helpful_reaction", action["path"]), action
    assert action["method"] == "post" and action["override"] is None, action
    with page.expect_response(lambda response: response.request.method == "POST" and
                              urlsplit(response.url).path == action["path"]) as submitted:
        button.tap()
    assert submitted.value.status == 200
    assert submitted.value.headers["content-type"].startswith("text/vnd.turbo-stream.html")
    expect(reaction.get_by_role("button", name="いいねを取り消す", exact=True)).to_be_visible()
    return action["path"]


def check_trial_history(browser, save_ring_practice, *, natural=False):
    with browser.new_context(viewport={"width": 390, "height": 844}, is_mobile=True, has_touch=True,
                             reduced_motion="reduce", service_workers="block") as context:
        page = context.new_page()
        trace = RecordTraffic(page)
        try:
            save_ring_practice(page)
            saved_url = page.url
            saved_path = urlsplit(saved_url).path
            search = page.get_by_role("button", name="ナオさんになって記録を探す", exact=True)
            with page.expect_response(lambda response: response.request.method == "POST" and
                                      urlsplit(response.url).path.endswith("/search_result")) as searched:
                search.tap()
            assert searched.value.status == 303
            expect(page.get_by_role("heading", name="あなたの記録が見つかりました！", exact=True)).to_be_visible()
            results_url = page.url
            results_path = urlsplit(results_url).path
            expect(page.locator(".guided-trial-found-card")).to_have_count(1)

            plant_url = urljoin(results_url, continuation(page).get_attribute("href"))
            plant_path = urlsplit(plant_url).path
            before_video = len(trace.requests)
            visits = []
            page.on("framenavigated", lambda frame: visits.append(frame.url) if frame == page.main_frame else None)
            finish_video(page, natural=natural)
            plant = page.locator(PLANT)
            expect(plant).to_be_visible()
            expect(page).to_have_url(plant_url)
            if natural:
                assert page.evaluate("sessionStorage.getItem('test-trial-history-ended')") == "true"
            methods = [method for method, path in trace.requests[before_video:] if path == plant_path]
            assert methods and set(methods) == {"GET"}, methods
            assert visits == [plant_url], visits
            expect_likes(plant, 4, 2)

            page.go_back()
            expect(page).to_have_url(results_url)
            expect(page.locator(".guided-trial-found-card")).to_be_visible()
            page.go_forward()
            expect(page).to_have_url(plant_url)
            expect_likes(plant, 4, 2)
            page.reload()
            expect_likes(plant, 4, 2)

            post_path = like(page, plant.locator(".record-helpful").first)
            reply_path = like(page, plant.locator(".trial-epilogue-comment .record-helpful"))
            assert post_path != reply_path
            expect_likes(plant, 5, 3)
            expect(page).to_have_url(plant_url)

            page.reload()
            expect(page).to_have_url(plant_url)
            expect_likes(plant, 5, 3)
            page.go_back()
            expect(page).to_have_url(results_url)
            page.go_forward()
            expect(page).to_have_url(plant_url)
            expect_likes(plant, 5, 3)

            party_link = plant.get_by_role("link", name="忘年会のお知らせを見る", exact=True)
            party_url = urljoin(page.url, party_link.get_attribute("href"))
            party_link.tap()
            expect(page).to_have_url(party_url)
            party = page.locator(PARTY)
            expect(party).to_be_visible()
            page.go_back()
            expect(page).to_have_url(plant_url)
            expect_likes(plant, 5, 3)
            page.go_forward()
            expect(page).to_have_url(party_url)
            party.get_by_role("link", name="葉っぱの話へ戻る", exact=True).tap()
            expect(page).to_have_url(plant_url)
            expect_likes(plant, 5, 3)

            plant.get_by_role("link", name="この投稿を開く", exact=True).tap()
            expect(page).to_have_url(urljoin(plant_url, plant_path))
            expect(page.get_by_role("heading", name="入り口に飾ってる観葉植物が好評です🌿",
                                    exact=True)).to_be_visible()
            page.go_back()
            expect(page).to_have_url(plant_url)
            expect_likes(plant, 5, 3)
            plant.get_by_role("link", name="体験の結びに戻る", exact=True).tap()
            expect(page.locator(".guided-trial-found-card")).to_be_visible()
            assert urlsplit(page.url).fragment == "trial-ending"

            writes = [(method, path) for method, path in trace.requests if method != "GET"]
            assert writes == [
                ("POST", f"{saved_path}/outcome"),
                ("POST", f"{results_path}/search_result"),
                ("POST", post_path),
                ("POST", reply_path),
            ], writes
            assert [(method, path, status) for method, path, status in trace.responses if method != "GET"] == [
                ("POST", f"{saved_path}/outcome", 303),
                ("POST", f"{results_path}/search_result", 303),
                ("POST", post_path, 200),
                ("POST", reply_path, 200),
            ], trace.responses
            assert all(status < 400 for _, _, status in trace.responses), trace.responses
        finally:
            for method, path, status in trace.responses:
                print(f"{method} {path} HTTP {status}")


if __name__ == "__main__":
    from trial_finale import save_ring_practice

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--browser", choices=("chromium", "chrome", "webkit"), default="chromium")
    parser.add_argument("--natural", action="store_true")
    args = parser.parse_args()
    with sync_playwright() as playwright:
        engine = playwright.webkit if args.browser == "webkit" else playwright.chromium
        options = {"channel": "chrome"} if args.browser == "chrome" else {}
        with engine.launch(**options) as browser:
            check_trial_history(browser, save_ring_practice, natural=args.natural)
