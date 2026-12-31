"""Check that another member's reply and completion preserve the editor and its selection."""

import os
import re
import subprocess
from uuid import uuid4

from playwright.sync_api import expect

from completed_consultation import check_completed_consultation

TEAM = "通知確認チーム"
TITLE = "貸出備品の確認"
ADVICE = "備品の裏側に型番が書かれています。"
CORRECTED_ADVICE = "備品の底面に型番が書かれています。"
RESULT = "購入店に確認して、交換窓口が分かりました。"
FOLLOWUP = "型番を窓口に伝えました。現在返事を待っています。"


def seed_members():
    suffix = uuid4().hex
    emails = [f"notify-writer-{suffix}@example.test", f"notify-reader-{suffix}@example.test"]
    password = uuid4().hex
    subprocess.run(
        ["bin/rails", "runner", "-"],
        input="""
abort "This check requires RAILS_ENV=test" unless Rails.env.test?
Team.transaction do
  team = Team.create!(name: ENV.fetch("TEAM_NAME"))
  members = %w[WRITER_EMAIL READER_EMAIL].map do |key|
    user = User.create!(email: ENV.fetch(key), password: ENV.fetch("TEST_PASSWORD"),
                        display_name: key, email_verified_at: Time.current)
    team.memberships.create!(user: user, role: "member", joined_at: Time.current, welcome_seen_at: Time.current)
  end
  category = Category.find_or_create_by!(name: "設備・備品")
  Category.find_or_create_by!(name: "お客様対応", team_id: nil)
  ConsultationForm.new(category_id: category.id, title: ENV.fetch("RECORD_TITLE"),
                       body: "備品の交換方法を知りたいです。\\n型番の場所も教えてください。",
                       submission_key: SecureRandom.uuid).save!(members.first)
end
""",
        text=True,
        check=True,
        env=dict(os.environ, WRITER_EMAIL=emails[0], READER_EMAIL=emails[1],
                 TEST_PASSWORD=password, TEAM_NAME=TEAM, RECORD_TITLE=TITLE),
    )
    return emails, password


def open_record(page, email, password):
    page.goto("http://127.0.0.1:3000/session/new")
    page.get_by_label("メールアドレス").fill(email)
    page.get_by_label("パスワード", exact=True).fill(password)
    page.get_by_role("button", name="ログイン").click()
    page.get_by_role("link", name=TEAM, exact=True).click()
    page.get_by_role("link", name=TITLE, exact=True).click()


def enter_draft(field, text):
    field.fill(text)
    field.evaluate("element => element.setSelectionRange(1, 2)")
    assert field.evaluate("el => [el.selectionStart, el.selectionEnd]") == [1, 2]


def review_notification(page, field, draft, notice, published_text):
    page.bring_to_front()
    expect(page.get_by_text(notice, exact=True)).to_be_visible(timeout=30000)
    expect(page.get_by_text(notice, exact=True)).to_be_in_viewport()
    expect(field).to_have_value(draft)
    expect(field).to_be_focused()
    selection = "el => [el.selectionStart, el.selectionEnd]"
    assert field.evaluate(selection) == [1, 2], "Notification changed the selection"
    with page.expect_popup() as popup:
        page.get_by_role("link", name="最新の相談を別タブで確認", exact=True).click()
    latest = popup.value
    expect(latest.get_by_text(published_text, exact=True)).to_be_visible()
    expect(field).to_have_value(draft)
    assert field.evaluate(selection) == [1, 2], "Reviewing the consultation changed the selection"
    return latest


def check_unavailable_polishing(page):
    button = page.get_by_role("button", name="整う", exact=True)
    expect(button).to_have_count(1)
    expect(button).to_be_visible()
    expect(button).to_be_disabled()
    expect(button).to_have_attribute("type", "button")
    expect(button).to_have_attribute("aria-describedby", "polish-unavailable-note")
    expect(page.locator("form").get_by_role("button", name="整う", exact=True)).to_have_count(0)
    expect(page.locator("#polish-hint")).to_have_count(0)
    note = page.locator("#polish-unavailable-note")
    expect(note).to_be_visible()
    expect(note).to_have_text("AIによる文章整理機能は今後提供予定です。体験チームでは、原文と整理後の例を見比べられます。")


def check_completion_switch(page, result, source):
    original = page.locator("textarea[name='outcome[proposed_texts][]']")
    adopt = page.get_by_role("button", name="選んだ原文で相談を完結する", exact=True)
    manual = page.get_by_role("button", name="手入力した対応結果で完結する", exact=True)
    actions = page.get_by_role("button", name=re.compile("完結する$"))
    toggle = page.locator(".completion-manual > summary")
    page.locator(".completion-categories > summary").click()
    category = page.get_by_role("checkbox", name="お客様対応", exact=True)
    category.check()
    form = page.locator("form[data-controller='outcome']")
    initial_url = page.url
    posts = []

    def track_post(request):
        if request.method == "POST":
            posts.append(request.method)

    page.on("request", track_post)
    form.evaluate("""form => {
        form.dataset.submitted = "no"
        form.addEventListener("submit", () => { form.dataset.submitted = "yes" })
    }""")

    def expect_no_submission():
        assert not posts, "Unexpected POST from the completion form"
        assert page.url == initial_url, "Unexpected navigation from the completion form"
        assert form.get_attribute("data-submitted") == "no", "Completion form submitted or replaced"

    def check_checkbox_enter():
        for checkbox in (category, source):
            checkbox.focus()
            expect(checkbox).to_be_focused()
            checkbox.press("Enter")
            expect_no_submission()
            expect(checkbox).to_be_checked()

    # The existing draft opens the manual editor on the initial preview.
    expect(manual).to_be_visible()
    expect(actions).to_have_count(1)
    expect(original).not_to_be_editable()
    result.press("Control+End")
    result.press("Enter")
    page.keyboard.insert_text("交換を依頼しました。")
    draft = RESULT + "\n交換を依頼しました。"
    expect(result).to_have_value(draft)
    expect_no_submission()

    for width in (1280, 390):
        page.set_viewport_size({"width": width, "height": 844})
        expect(toggle.get_by_text("手入力を閉じて原文の確認に戻る", exact=True)).to_be_visible()
        toggle.click()
        expect(toggle.get_by_text("手入力で記録する", exact=True)).to_be_visible()
        expect(adopt).to_be_visible()
        expect(actions).to_have_count(1)
        expect(result).to_be_hidden()
        expect(original).to_be_visible()
        assert page.locator(".completion-adopt").evaluate("el => el.scrollWidth <= el.clientWidth + 1")
        expect_no_submission()
        check_checkbox_enter()
        toggle.click()
        expect(manual).to_be_visible()
        expect(actions).to_have_count(1)
        expect(original).to_be_visible()
        expect(original).to_have_value(CORRECTED_ADVICE)
        expect(result).to_have_value(draft)
        expect(source).to_be_checked()
        expect(category).to_be_checked()
        assert page.locator(".completion-manual").evaluate("el => el.scrollWidth <= el.clientWidth + 1")
        expect_no_submission()
        check_checkbox_enter()

    category.press("Space")
    expect(category).not_to_be_checked()
    category.press("Space")
    expect(category).to_be_checked()
    expect_no_submission()

    toggle.press("Enter")
    expect(adopt).to_be_visible()
    expect(actions).to_have_count(1)
    expect_no_submission()
    toggle.press("Space")
    expect(manual).to_be_visible()
    expect(actions).to_have_count(1)
    expect(result).to_have_value(draft)
    expect_no_submission()
    page.remove_listener("request", track_post)
    result.fill(RESULT)


def complete_with_manual_result_when_ai_is_disabled(page):
    result = page.get_by_label("対応結果", exact=True)
    page.get_by_text("手入力で記録する", exact=True).click()
    result.fill(RESULT)
    expect(page.get_by_role("heading", name="掲載に使う発言を選ぶ", exact=True)).to_be_visible()
    source = page.get_by_role("checkbox", name=CORRECTED_ADVICE)
    expect(source).not_to_be_checked()
    source.check()
    expect(page.get_by_text("1件選択中", exact=True)).to_be_visible()
    check_unavailable_polishing(page)
    page.get_by_role("button", name="選んだ原文を使う", exact=True).click()
    expect(page.get_by_role("heading", name="選んだ原文の確認", exact=True)).to_be_visible()
    expect(page.locator("textarea[name='outcome[proposed_texts][]']")).to_have_value(CORRECTED_ADVICE)
    expect(result).to_have_value(RESULT)
    page.get_by_text("発言を選び直す", exact=True).click()
    expect(source).to_be_checked()
    check_completion_switch(page, result, source)
    page.get_by_role("button", name="手入力した対応結果で完結する", exact=True).click()
    outcome = page.locator("section").filter(has=page.get_by_role("heading", name="対応結果", exact=True))
    expect(outcome).to_have_count(1)
    expect(outcome.get_by_text(RESULT, exact=True)).to_be_visible()


def check_consultation_updates(browser):
    emails, password = seed_members()
    writer, reader = [browser.new_page(viewport={"width": 390, "height": 844}) for _ in emails]
    for page, email in zip((writer, reader), emails):
        open_record(page, email, password)

    writer.get_by_role("link", name="対応結果を記録する", exact=True).click()
    result = writer.get_by_label("対応結果", exact=True)
    enter_draft(result, RESULT)
    reply = reader.get_by_label("返信の本文", exact=True)
    reply.fill(ADVICE)
    reader.get_by_role("button", name="返信する", exact=True).click()
    expect(reader.get_by_text(ADVICE, exact=True)).to_be_visible()
    latest = review_notification(writer, result, RESULT, "新しい返信が届きました。", ADVICE)
    latest.close()

    enter_draft(result, RESULT)
    item = reader.get_by_role("listitem").filter(has=reader.get_by_text(ADVICE, exact=True))
    item.get_by_role("link", name="この投稿を訂正する", exact=True).click()
    reader.get_by_label("訂正後の本文", exact=True).fill(CORRECTED_ADVICE)
    reader.get_by_role("button", name="訂正を保存する", exact=True).click()
    expect(reader.get_by_text(CORRECTED_ADVICE, exact=True)).to_be_visible()
    latest = review_notification(writer, result, RESULT, "返信が訂正されました。", CORRECTED_ADVICE)

    enter_draft(reply, FOLLOWUP)
    latest.get_by_role("link", name="対応結果を記録する", exact=True).click()
    complete_with_manual_result_when_ai_is_disabled(latest)
    finished = review_notification(reader, reply, FOLLOWUP, "相談が完結しました。", RESULT)
    check_completed_consultation(finished, CORRECTED_ADVICE)
    finished.close()
    latest.close()
    writer.close()
    reader.close()
