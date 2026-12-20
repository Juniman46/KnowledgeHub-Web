"""Check that epilogue reactions change their counts without moving the surrounding text."""

import re
from urllib.parse import urljoin

from playwright.sync_api import expect, sync_playwright

from trial_finale import save_ring_practice
from trial_video import continuation


def geometry(reaction):
    return reaction.evaluate("""reaction => {
      const comment = reaction.closest('.trial-epilogue-comment');
      const text = comment ? comment.querySelector('p') : reaction.previousElementSibling;
      const name = comment?.querySelector('header strong');
      return [reaction, text, name].filter(Boolean).map(element => {
        const rect = element.getBoundingClientRect();
        return [rect.left, rect.top + window.scrollY, rect.width, rect.height];
      });
    }""")


def react_in_place(reaction, *, undo=False):
    count = reaction.locator(".record-helpful-number")
    before_count = int(count.inner_text().rstrip("件"))
    before = geometry(reaction)
    label = "いいねを取り消す" if undo else "いいね"
    next_label = "いいね" if undo else "いいねを取り消す"
    button = reaction.get_by_role("button", name=label, exact=True)
    button.focus()
    button.press("Enter")
    expect(count).to_have_text(f"{before_count + (-1 if undo else 1)}件")
    expect(reaction.get_by_role("button", name=next_label, exact=True)).to_be_focused()
    after = geometry(reaction)
    assert all(abs(a - b) <= 1 for start, end in zip(before, after) for a, b in zip(start, end)), (before, after)


def counts(scene):
    return scene.locator(".record-helpful-number").all_text_contents()


def enlarge_text(page, width):
    if width == 320:
        page.add_style_tag(content="html { font-size: 125%; }")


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


if __name__ == "__main__":
    with sync_playwright() as playwright:
        with playwright.chromium.launch() as browser:
            for width in (320, 390, 440):
                check_reaction_layout(browser, width)
                print(f"Reaction layout and counts passed at {width}px")
