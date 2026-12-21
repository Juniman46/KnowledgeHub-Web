"""Use the authenticated private trial and find an outcome through standard search."""

import re
from urllib.parse import parse_qs, urlsplit
from uuid import uuid4

from playwright.sync_api import expect, sync_playwright

from password_visibility import account_links
from personal_invitations import ORIGIN, sign_in

PLANT = "入り口に飾ってる観葉植物が好評です🌿"
RINGS = "棚のリング、8個のうち7個使える？"
ANSWER = "ミナさんに教わった「最初と今で、腰の感覚はどう違う？」という声かけを試したら、お客様自身が腰の変化に気づいてくれました。"
CURRENT_STAGE = 'main > .guided-trial-progress [aria-current="step"], #trial-found-record [aria-current="step"]'


def register(page):
    email = f"guided-trial-{uuid4().hex}@example.test"
    password = uuid4().hex
    page.goto(ORIGIN)
    page.get_by_role("link", name="アカウントを作成", exact=True).click()
    page.get_by_label("表示名", exact=True).fill("体験テスター")
    page.get_by_label("メールアドレス", exact=True).fill(email)
    page.get_by_label("パスワード", exact=True).fill(password)
    page.get_by_role("button", name="新規登録", exact=True).click()
    expect(page.get_by_role("heading", name="確認メールのご案内")).to_be_visible()
    page.goto(ORIGIN + account_links(email)["confirmation"])
    sign_in(page, email, password)
    return email, password


def find(page, keyword):
    page.get_by_role("searchbox", name="キーワード", exact=True).fill(keyword)
    page.get_by_role("button", name="検索", exact=True).click()


def check_result_search_navigation(page, keyword):
    query = page.get_by_role("searchbox", name="キーワード", exact=True)
    expected_context = parse_qs(urlsplit(page.url).query)
    assert "find_record" in expected_context and "q" not in expected_context

    page.evaluate("""() => {
      document.documentElement.dataset.waitingForTrialSearch = "true";
      document.addEventListener("turbo:load", () => {
        delete document.documentElement.dataset.waitingForTrialSearch;
      }, { once: true });
    }""")
    with page.expect_response(
        lambda response: response.request.method == "POST" and urlsplit(response.url).path.endswith("/search_result")
    ) as result:
        page.get_by_role("button", name="検索", exact=True).click()
    assert result.value.status == 303
    assert parse_qs(urlsplit(result.value.headers["location"]).query) == expected_context
    page.wait_for_function("!document.documentElement.hasAttribute('data-waiting-for-trial-search')")

    page.get_by_role("link", name="表題順", exact=True).click()
    expect(page.get_by_role("link", name="表題順", exact=True)).to_have_attribute("aria-current", "true")
    expect(query).to_have_value(keyword)
    page.locator(".guided-trial-found-card h2 a").click()
    expect(page.get_by_role("button", name="ナオさんになって記録を探す", exact=True)).to_be_visible()
    detail_params = parse_qs(urlsplit(page.url).query)
    assert detail_params.get("find_record") == expected_context["find_record"] and "q" not in detail_params
    page.get_by_role("link", name="チームの記録に戻る", exact=True).click()
    expect(query).to_have_value(keyword)
    page.get_by_role("link", name="検索を解除", exact=True).click()
    expect(query).to_have_value("")
    assert "find_record" not in parse_qs(urlsplit(page.url).query)


def check_plant(page):
    find(page, "観葉植物")
    expect(page.locator(".record-card")).to_have_count(1)
    page.get_by_role("link", name=PLANT, exact=True).click()
    expect(page.get_by_role("heading", name=PLANT, exact=True, level=1)).to_be_visible()
    photo = page.get_by_role("img", name="スタジオの入り口に飾った、白い鉢のモンステラ")
    photo.evaluate("img => img.decode()")
    with page.expect_popup() as popup:
        photo.click()
    enlarged = popup.value
    expect(enlarged.locator("img")).to_be_visible()
    enlarged.locator("img").evaluate("img => img.decode()")
    enlarged.close()
    expect(page.get_by_text("お客様からの声、聞けてうれしい！", exact=False)).to_be_visible()
    post_reaction = page.locator(".record-helpful").first
    expect(post_reaction.locator(".record-helpful-number")).to_have_text("4件")
    post_reaction.get_by_role("button", name="いいね", exact=True).click()
    expect(post_reaction.locator(".record-helpful-number")).to_have_text("5件")
    post_reaction.get_by_role("button", name="いいねを取り消す", exact=True).click()
    expect(post_reaction.locator(".record-helpful-number")).to_have_text("4件")
    page.get_by_text("コメントする", exact=True).click()
    page.get_by_label("コメントの本文", exact=True).fill("白い鉢が入り口に合っています。\nお客様の感想を教えてくれてありがとう！")
    page.get_by_role("button", name="コメントを投稿する", exact=True).click()
    expect(page.get_by_text("お客様の感想を教えてくれてありがとう！", exact=False)).to_have_count(1)


def check_tidy_reactions(page):
    find(page, "誰や〜！笑")
    card = page.locator(".record-card")
    expect(card).to_have_count(1)
    total = card.locator(".record-helpful-total")
    original = card.locator(".record-helpful").first
    expect(total).to_have_text("「いいね」合計 6件（コメント分を含む）")
    expect(original.locator(".record-helpful-count")).to_have_text("この投稿へのいいね 4件")
    original.get_by_role("button", name="いいね", exact=True).click()
    expect(total).to_have_text("「いいね」合計 7件（コメント分を含む）")
    expect(original.locator(".record-helpful-count")).to_have_text("この投稿へのいいね 5件")
    original.get_by_role("button", name="いいねを取り消す", exact=True).click()
    expect(total).to_have_text("「いいね」合計 6件（コメント分を含む）")
    expect(original.locator(".record-helpful-count")).to_have_text("この投稿へのいいね 4件")


def check_ending_motion(page):
    ending = page.locator(".guided-trial-ending")
    closing = ending.locator('[data-trial-line="closing"]')
    create = ending.locator(".guided-trial-next-actions > .studio-action").filter(has_text="自分のチームを作る")
    expect(ending).to_have_attribute("data-trial-narration-state", "playing", timeout=8000)
    assert closing.evaluate("line => Number(getComputedStyle(line).opacity)") < 1
    action_y = create.evaluate("link => link.getBoundingClientRect().y")
    page.keyboard.press("Escape")
    expect(ending).not_to_have_attribute("data-trial-narration-state", re.compile(".+"))
    assert closing.evaluate("line => Number(getComputedStyle(line).opacity)") == 1
    assert abs(create.evaluate("link => link.getBoundingClientRect().y") - action_y) < 1

    page.reload()
    ending.scroll_into_view_if_needed()
    expect(ending).not_to_have_attribute("data-trial-narration-state", re.compile(".+"))
    assert closing.evaluate("line => Number(getComputedStyle(line).opacity)") == 1


def check_rings_and_practice(page, trial_url):
    page.goto(trial_url)
    example = page.get_by_role("link", name="リング", exact=True)
    page.get_by_role("link", name="「リング」で探してみる", exact=True).click()
    cards = page.locator(".record-card")
    expect(cards).to_have_count(2)
    expect(cards.first).to_contain_text(RINGS)
    expect(cards.first).to_contain_text("青いテープの2個は隣のクラス専用です")
    expect(page.get_by_role("heading", name="仲間の経験が見つかりました！")).to_be_in_viewport()
    expect(page.locator(".records-result-count")).to_be_in_viewport()
    expect(cards.first.locator("h2")).to_be_in_viewport()
    example.click()
    expect(cards).to_have_count(9)
    find(page, "リング")
    expect(cards).to_have_count(2)
    page.get_by_role("link", name="相談中", exact=True).click()
    expect(cards).to_have_count(0)
    page.get_by_role("link", name="リフォーマー", exact=True).click()
    expect(cards.first).to_contain_text("3番のリフォーマー、点検はいつ？")
    find(page, "リング")
    expect(cards).to_have_count(2)
    card = cards.first
    expect(card.get_by_text("実は、この答え。", exact=True)).to_be_visible()
    expect(card.get_by_text("仲間のいろんな声をもとに、AIがわかりやすい文章に整えています。", exact=True)).to_be_visible()
    preview = card.get_by_text("この答え、どうやって整ったの？", exact=False)
    preview.click()
    expect(card).to_contain_text("体験用の保存済み要約です。入力内容は外部AIに送信しません。")
    expect(card).to_contain_text("予備を1個置いといたよ。")
    panel = card.locator(".guided-trial-example")
    expect(panel.get_by_role("heading", name="【結果】", exact=True)).to_be_hidden()
    expect(panel.locator(".guided-trial-sources li")).to_have_count(4)
    panel.get_by_text("AIでやりとりを整えてみる", exact=False).click()
    expect(panel.get_by_role("heading", name="【結果】", exact=True)).to_be_visible()
    expect(panel.get_by_text("これが、ナレハブの『整う』です。", exact=True)).to_be_visible()
    expect(panel.get_by_text("補足を見る", exact=True)).to_be_visible()
    expect(panel.get_by_text("ミナさんが棚の在庫を確認し", exact=False)).to_be_hidden()
    panel.get_by_text("補足を見る", exact=True).click()
    expect(panel.get_by_text("ミナさんが棚の在庫を確認し", exact=False)).to_be_visible()
    card.get_by_role("link", name="仲間からの返信を見る", exact=True).click()
    expect(page.get_by_role("heading", name="練習用の相談", exact=True)).to_be_visible()
    expect(page.get_by_role("heading", name="翌日のレッスンを終えて", exact=True)).to_be_visible()
    expect(page.get_by_text("第1版", exact=True)).to_have_count(0)
    body = page.locator("#outcome_body")
    use_example = page.get_by_role("button", name="入力例を使う", exact=True)
    expect(body).to_have_value("")
    body.fill("下書き")
    expect(use_example).to_be_disabled()
    body.clear()
    use_example.click()
    expect(body).to_have_value(ANSWER)
    expect(body).not_to_be_focused()
    expect(page.get_by_text("入力例を反映しました", exact=False)).to_be_visible()
    page.get_by_role("button", name="結果を記録して完結する", exact=True).click()
    expect(page.get_by_role("heading", name="あなたの経験が、チームの知識になりました！", exact=True)).to_be_visible()
    expect(page.locator(CURRENT_STAGE)).to_have_text("③ 残す")
    handoff = page.locator(".guided-trial-handoff")
    expect(handoff.locator('[data-trial-marker="yui"]')).to_have_text("ユイさんの記録")
    expect(handoff.locator('[data-trial-line="handoff-helped"]')).to_have_text("あなたを助けました。")
    expect(page.get_by_text(ANSWER, exact=True).first).to_be_visible()
    expect(page.get_by_text("その他の操作", exact=True)).to_be_visible()
    expect(page.get_by_role("button", name="助かった", exact=True)).to_have_count(0)
    page.get_by_role("button", name="ナオさんになって記録を探す", exact=True).click()
    expect(page.get_by_role("searchbox", name="キーワード", exact=True)).to_have_value("エレファント")
    expect(page.get_by_role("heading", name="あなたの記録が見つかりました！", exact=True)).to_be_in_viewport()
    expect(cards).to_have_count(2)
    expect(page.locator(".records-result-count")).to_have_text("2件")
    expect(page.locator(CURRENT_STAGE)).to_have_text("✓ 完了")
    expect(page.locator(".guided-trial-found-card h2 mark")).to_have_text("エレファント")
    expect(page.locator(".guided-trial-found-card").get_by_text(ANSWER, exact=True)).to_be_visible()
    expect(page.locator(".guided-trial-found-card").get_by_role("button", name="助かった", exact=True)).to_have_count(0)
    ending = page.locator(".guided-trial-ending")
    expect(ending.locator('[data-trial-line="opening-helped"]')).to_have_text("仲間の経験があなたを助けました。")
    expect(ending.locator(".guided-trial-nao-quote")).to_have_text("最初と今でどう違うか、私も聞いてみよ。ありがとう！")
    check_ending_motion(page)
    check_result_search_navigation(page, "エレファント")


def check_new_consultation(page):
    page.emulate_media(reduced_motion="reduce")
    register(page)
    page.get_by_role("button", name="まずは体験してみる", exact=True).click()
    page.get_by_role("link", name="みんなに聞く", exact=True).click()
    page.get_by_role("combobox", name="カテゴリ", exact=True).select_option(label="設備・備品")
    page.get_by_label("一覧の表題", exact=True).fill("エレファント レッスン後の相談")
    page.get_by_label("相談文", exact=True).fill("次のレッスンのために、マットの安全な置き場所を教えてください。")
    page.get_by_role("button", name="投稿内容を確認", exact=True).click()
    page.get_by_role("button", name="この内容で投稿する", exact=True).click()
    expect(page.get_by_text("相談を投稿できました！", exact=True)).to_be_visible()
    expect(page.get_by_role("heading", name="仲間から返信が届いたら？", exact=True)).to_be_visible()
    expect(page.locator("#outcome_body")).to_be_hidden()
    original_url = page.url
    practice_link = page.get_by_role("link", name="返信が届いた例を見る", exact=True)
    practice_link.click()
    body = page.locator("#outcome_body")
    practice_body = page.locator('#outcome_body[data-trial-answer-target="input"]')
    answer = "ミナさんに教えてもらった声かけを試してみました。お客様自身でこしのへんかに気づいてもらえました。"
    expect(page.get_by_role("heading", name="練習用の相談", exact=True)).to_be_visible()
    practice_body.fill(answer)
    expect(page.get_by_role("button", name="入力例を使う", exact=True)).to_be_disabled()
    page.get_by_role("link", name="投稿した相談に戻る", exact=True).click()
    expect(page).to_have_url(original_url)
    practice_link.click()
    expect(practice_body).to_have_value(answer)
    expect(page.get_by_role("button", name="入力例を使う", exact=True)).to_be_disabled()
    page.get_by_role("button", name="結果を記録して完結する", exact=True).click()
    expect(page.get_by_text(answer, exact=True).first).to_be_visible()
    handoff = page.locator(".guided-trial-handoff")
    expect(handoff.locator('[data-trial-line="handoff-yui"]')).to_have_count(0)
    expect(handoff).to_have_attribute("data-trial-narration-duration-value", "4220")
    practice_url = page.url
    page.get_by_role("button", name="ナオさんになって記録を探す", exact=True).click()
    expect(page.get_by_role("searchbox", name="キーワード", exact=True)).to_have_value("エレファント")
    expect(page.locator(".record-card")).to_have_count(3)
    ending = page.locator(".guided-trial-ending")
    expect(ending.locator('[data-trial-line="opening"]')).to_have_text("困ったときに、チームの記録を探せます。")
    expect(ending.locator(".guided-trial-nao-quote")).to_have_text("同じ悩みの記録、ここにあったんや。残してくれてありがとう！")
    expect(ending).not_to_have_attribute("data-trial-narration-state", re.compile(".+"))
    check_result_search_navigation(page, "エレファント")

    page.goto(original_url)
    expect(page.get_by_role("link", name="完結した例を見る", exact=True)).to_be_visible()
    page.get_by_text("自分で解決したときは結果を記録する", exact=True).click()
    body.fill("奥の棚に戻しました。")
    page.get_by_role("button", name="結果を記録して完結する", exact=True).click()
    expect(page.get_by_role("heading", name="相談がチームの知識になりました！", exact=True)).to_be_visible()
    page.goto(practice_url)
    page.get_by_role("button", name="ナオさんになって記録を探す", exact=True).click()
    expect(page.locator(".record-card").first).to_contain_text("エレファント レッスン後の相談")
    expect(page.locator("#trial-found-record")).to_be_focused()
    expect(page.locator(".guided-trial-found-card h2")).to_be_in_viewport()


def check_trial(browser):
    with browser.new_context(viewport={"width": 390, "height": 844}, service_workers="block") as context:
        external_requests = []

        def local_only(route):
            if route.request.url.startswith(ORIGIN + "/"):
                return route.continue_()
            external_requests.append(route.request.url)
            route.abort()

        context.route("**/*", local_only)
        page = context.new_page()
        email, password = register(page)
        page.get_by_role("button", name="まずは体験してみる", exact=True).click()
        expect(page).to_have_url(re.compile(r"/teams/\d+/records$"), timeout=15_000)
        trial_url = page.url
        expect(page.locator(".guided-trial-intro").first).to_contain_text("投稿や返信は、あなただけに見えます。")
        for width in (320, 390, 430, 1200):
            page.set_viewport_size({"width": width, "height": 844})
            assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), width
        page.set_viewport_size({"width": 390, "height": 844})
        expect(page.locator(".record-card")).to_have_count(9)
        expect(page.locator(".record-card").first).to_contain_text(PLANT)
        find(page, "腰の変化")
        expect(page.locator(".record-card")).to_have_count(0)
        check_plant(page)
        page.goto(trial_url)
        check_tidy_reactions(page)
        check_rings_and_practice(page, trial_url)
        page.goto(ORIGIN + "/account")
        page.get_by_role("button", name="ログアウト", exact=True).click()
        sign_in(page, email, password)
        page.get_by_role("button", name="体験チームに戻る", exact=True).click()
        expect(page).to_have_url(trial_url)
        expect(page.locator(CURRENT_STAGE)).to_have_text("✓ 完了")
        find(page, "腰の変化")
        expect(page.locator(".record-card")).to_have_count(1)
        page.goto(ORIGIN + "/account")
        page.get_by_role("button", name="ログアウト", exact=True).click()
        check_new_consultation(page)
        assert not external_requests


if __name__ == "__main__":
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        try:
            check_trial(browser)
        finally:
            browser.close()
