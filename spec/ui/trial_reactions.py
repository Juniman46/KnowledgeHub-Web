"""Check in-place shared reactions in the epilogue, detail, and list."""

import re
from urllib.parse import urljoin

from playwright.sync_api import expect, sync_playwright

from guided_trial import PLANT
from trial_finale import save_ring_practice
from trial_video import continuation

PARTY = "忘年会、遅番組も待ってるで〜🍻"


def geometry(reaction):
    return reaction.evaluate("""reaction => {
      const comment = reaction.closest('.trial-epilogue-comment, .record-comment-anchor');
      const text = comment ? comment.querySelector('p.consultation-body, .record-addendum-body, header + p') : reaction.previousElementSibling;
      const name = comment?.querySelector('header strong, .record-entry-meta strong, .record-updated');
      const follows = (first, second) => first.compareDocumentPosition(second) & Node.DOCUMENT_POSITION_FOLLOWING;
      if (comment && (!name || !text || !follows(name, text) || !follows(text, reaction))) {
        throw new Error('Expected comment author, body, then reaction');
      }
      return [reaction, text, name].filter(Boolean).map(element => {
        const rect = element.getBoundingClientRect();
        return [rect.left, rect.top + window.scrollY, rect.width, rect.height];
      });
    }""")


def react_in_place(reaction, *, undo=False):
    count = reaction.locator(".record-helpful-number")
    before_count = int(count.inner_text().rstrip("件"))
    label = "いいねを取り消す" if undo else "いいね"
    next_label = "いいね" if undo else "いいねを取り消す"
    button = reaction.get_by_role("button", name=label, exact=True)
    button.focus()
    before = geometry(reaction)
    before_scroll = reaction.evaluate("() => window.scrollY")
    button.press("Enter")
    expect(count).to_have_text(f"{before_count + (-1 if undo else 1)}件")
    updated = reaction.get_by_role("button", name=next_label, exact=True)
    expect(updated).to_be_focused()
    expect(updated).to_have_text("いいね" if undo else "取り消す")
    if not undo:
        expect(updated).to_have_css("background-color", "rgb(225, 234, 210)")
    assert updated.evaluate("""button => {
      const word = document.createRange();
      word.selectNodeContents(button);
      const control = button.closest('.record-helpful');
      const bounds = control.getBoundingClientRect();
      return word.getClientRects().length === 1 && button.scrollWidth <= button.clientWidth
        && control.scrollWidth <= control.clientWidth + 1 && bounds.left >= -1 && bounds.right <= innerWidth + 1;
    }""")
    after = geometry(reaction)
    assert all(abs(a - b) <= 1 for start, end in zip(before, after) for a, b in zip(start, end)), (before, after)
    assert abs(reaction.evaluate("() => window.scrollY") - before_scroll) <= 1


def counts(scene):
    return scene.locator(".record-helpful-number").all_text_contents()


def enlarge_text(page, width):
    if width == 320:
        page.add_style_tag(content="html { font-size: 200%; }")


def check_detail_and_list(page, plant, width):
    plant.get_by_role("link", name="この投稿を開く", exact=True).tap()
    expect(page.get_by_role("heading", name=PLANT, exact=True)).to_be_visible()
    enlarge_text(page, width)
    page.get_by_text("コメントする", exact=True).tap()
    draft = page.get_by_role("textbox", name="コメントの本文")
    draft.fill("まだ送信していないコメントです。")
    detail_comment = page.locator(".record-comment-anchor .record-helpful--shared").first
    expect(detail_comment.locator(".record-helpful-number")).to_have_text("3件")
    react_in_place(detail_comment, undo=True)
    expect(draft).to_be_visible()
    expect(draft).to_have_value("まだ送信していないコメントです。")
    expect(page.locator(".record-outcome .record-helpful-number")).to_have_text("5件")

    page.get_by_role("link", name="チームの記録に戻る", exact=True).tap()
    card = page.locator(".record-card").filter(has=page.get_by_role("link", name=PLANT, exact=True))
    expect(card).to_have_count(1)
    enlarge_text(page, width)
    comments = card.locator("details.record-addenda")
    comments.locator("summary").tap()
    comment = comments.locator(".record-helpful--shared").first
    expect(comment.locator(".record-helpful-number")).to_have_text("2件")
    react_in_place(comment)
    assert comments.evaluate("details => details.open")
    expect(card.locator(".record-footer .record-helpful-number")).to_have_text("5件")
    expect(card.locator(".record-helpful-total")).to_have_text("「いいね」合計 8件（コメント分を含む）")


def check_party_activity(page, party, epilogue_yui):
    epilogue_url = page.url
    party.get_by_role("link", name="この投稿を開く", exact=True).tap()
    expect(page.get_by_role("heading", name=PARTY, exact=True)).to_be_visible()
    detail_yui = page.locator(".record-comment-anchor").filter(
        has=page.get_by_text("ユイ", exact=True)
    ).locator(".record-helpful--shared")
    expect(detail_yui.locator(".record-helpful-number")).to_have_text("0件")
    react_in_place(detail_yui)

    original = "遅番のあとに参加します。\nからあげも楽しみです。"
    third_line = "レモンは別添えでお願いします！"
    corrected = f"{original}\n{third_line}"
    page.get_by_text("コメントする", exact=True).tap()
    page.get_by_role("textbox", name="コメントの本文").fill(original)
    page.get_by_role("button", name="コメントを投稿する", exact=True).tap()
    own_detail = page.locator(".record-comment-anchor").filter(
        has=page.get_by_role("link", name="このコメントを訂正する", exact=True)
    )
    own_body = own_detail.locator(".consultation-body")
    expect(own_body).to_have_text(original)
    assert own_body.text_content().strip() == original
    own_detail.get_by_role("link", name="このコメントを訂正する", exact=True).tap()
    editor = page.get_by_role("textbox", name="訂正後の本文")
    expect(editor).to_have_value(original)
    editor.fill(corrected)
    page.get_by_role("button", name="訂正を保存する", exact=True).tap()
    expect(own_body).to_have_text(corrected)
    assert own_body.text_content().strip() == corrected

    page.get_by_role("link", name="チームの記録に戻る", exact=True).tap()
    card = page.locator(".record-card").filter(has=page.get_by_role("link", name=PARTY, exact=True))
    comments = card.locator("details.record-addenda")
    comments.locator("summary").tap()
    own = comments.locator(".record-comment-anchor").filter(has_text=third_line)
    own.get_by_role("link", name="訂正済みのコメントの訂正履歴を見る", exact=True).tap()
    expect(page.get_by_role("heading", name="訂正履歴", exact=True)).to_be_visible()
    expect(page.get_by_role("heading", name="第2版の訂正", exact=True)).to_be_visible()
    versions = page.locator("section .consultation-body")
    assert [body.strip() for body in versions.all_text_contents()] == [original, corrected]
    page.get_by_role("link", name="記録に戻る", exact=True).tap()
    expect(own.locator(".record-addendum-body")).to_have_text(corrected)
    assert comments.evaluate("details => details.open")

    own_reaction = own.locator(".record-helpful--shared")
    list_yui = comments.locator(".record-comment-anchor").filter(
        has=page.locator(".record-updated").filter(has_text="ユイ")
    ).locator(".record-helpful--shared")
    total = card.locator(".record-helpful-total")
    updated_at = card.locator(".record-card-meta .record-updated time")
    initial_timestamp = updated_at.get_attribute("datetime")
    expect(total).to_have_text("「いいね」合計 7件（コメント分を含む）")
    expect(own_reaction.locator(".record-helpful-number")).to_have_text("0件")
    expect(list_yui.locator(".record-helpful-number")).to_have_text("1件")
    before = counts(comments)
    react_in_place(own_reaction)
    assert sum(old != new for old, new in zip(before, counts(comments))) == 1
    expect(total).to_have_text("「いいね」合計 8件（コメント分を含む）")
    expect(updated_at).to_have_attribute("datetime", initial_timestamp)
    react_in_place(own_reaction, undo=True)
    assert counts(comments) == before
    expect(total).to_have_text("「いいね」合計 7件（コメント分を含む）")
    page.reload()
    expect(total).to_have_text("「いいね」合計 7件（コメント分を含む）")
    expect(updated_at).to_have_attribute("datetime", initial_timestamp)

    page.goto(epilogue_url)
    expect(epilogue_yui.locator(".record-helpful-number")).to_have_text("1件")
    page.go_back()
    expect(total).to_have_text("「いいね」合計 7件（コメント分を含む）")
    react_in_place(list_yui, undo=True)
    expect(total).to_have_text("「いいね」合計 6件（コメント分を含む）")
    expect(updated_at).to_have_attribute("datetime", initial_timestamp)
    page.goto(epilogue_url)
    expect(epilogue_yui.locator(".record-helpful-number")).to_have_text("0件")


def check_reaction_layout(browser, width):
    with browser.new_context(viewport={"width": width, "height": 844}, is_mobile=True,
                             has_touch=True, reduced_motion="reduce") as context:
        page = context.new_page()
        save_ring_practice(page)
        page.get_by_role("button", name="ナオさんになって記録を探す", exact=True).click()
        expect(page.locator(".guided-trial-found-card")).to_be_visible()
        plant_url = urljoin(page.url, continuation(page).get_attribute("href"))
        page.goto(plant_url)
        enlarge_text(page, width)
        plant = page.locator('main.trial-epilogue[data-scene="plant"]')
        assert counts(plant) == ["4件", "2件"]
        react_in_place(plant.locator(".record-helpful").first)
        react_in_place(plant.locator(".trial-epilogue-comment .record-helpful"))
        page.reload()
        assert counts(plant) == ["5件", "3件"]

        plant.get_by_role("link", name="忘年会のお知らせを見る", exact=True).click()
        party = page.locator('main.trial-epilogue[data-scene="party"]')
        expect(party).to_be_visible()
        enlarge_text(page, width)
        yui = party.locator(".trial-epilogue-comment").filter(
            has=page.get_by_text(re.compile(r"^ユイ$"))
        ).locator(".record-helpful")
        expect(yui.locator(".record-helpful-number")).to_have_text("0件")
        before = counts(party)
        react_in_place(yui)
        after = counts(party)
        assert sum(before_count != after_count for before_count, after_count in zip(before, after)) == 1
        react_in_place(yui, undo=True)
        assert counts(party) == before
        if width == 390:
            check_party_activity(page, party, yui)
        party.get_by_role("link", name="葉っぱの話へ戻る", exact=True).tap()
        expect(plant).to_be_visible()
        check_detail_and_list(page, plant, width)


if __name__ == "__main__":
    with sync_playwright() as playwright:
        with playwright.chromium.launch() as browser:
            for width in (320, 390, 440):
                check_reaction_layout(browser, width)
                print(f"Reaction layout and counts passed at {width}px")
