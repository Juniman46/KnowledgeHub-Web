import { Controller } from "@hotwired/stimulus"

// The draft stays in the original form. This dialog only fetches the selected
// record, and has its own reply form and submission key.
export default class extends Controller {
  static targets = ["back", "caption", "title", "notice", "error", "entries",
    "form", "body", "actions", "reply", "resolve"]

  connect() {
    this.replies = new Map()
  }

  disconnect() {
    this.request?.abort()
    this.replies.clear()
  }

  async show(opener, draftTitle) {
    this.opener = opener
    this.inMatch = !!opener.closest("[data-match-id]")
    this.backTarget.textContent = this.inMatch ? "似た相談に戻る" : "引用元を閉じる"
    this.captionTarget.textContent = draftTitle
    this.titleTarget.textContent = "相談の記録"
    this.entriesTarget.replaceChildren()
    this.errorTarget.hidden = this.actionsTarget.hidden = this.formTarget.hidden = true
    this.noticeTarget.hidden = false
    this.noticeTarget.textContent = "記録を読み込んでいます…"
    this.element.showModal()
    this.element.scrollTop = 0

    const { readerUrl, recordId } = opener.dataset
    const request = this.request = new AbortController()
    try {
      const response = await fetch(readerUrl, { signal: request.signal, headers: { Accept: "application/json" } })
      if (!response.ok || response.redirected) throw new Error()
      const result = await response.json()
      if (request.signal.aborted) return

      this.noticeTarget.hidden = true
      this.titleTarget.textContent = result.title
      this.entriesTarget.innerHTML = result.html
      this.actionsTarget.hidden = !this.inMatch
      this.resolveTarget.hidden = result.status !== "completed"
      this.replyTarget.hidden = !result.reply
      if (result.reply) {
        const draft = this.replies.get(recordId)
        this.reply = { ...result.reply, key: draft?.key || result.reply.key }
        this.formTarget.querySelector("button[type=submit]").disabled = false
        this.bodyTarget.value = draft?.text || ""
        if (opener.hasAttribute("data-reader-reply")) this.writeReply()
      }
    } catch {
      if (!request.signal.aborted) {
        this.noticeTarget.hidden = true
        this.showError("記録を開けませんでした。書きかけの相談はそのままです。")
      }
    }
  }

  hide() {
    this.request?.abort()
    this.keepReply()
    this.reply = null
    this.element.close()
    this.opener.focus({ preventScroll: true })
  }

  keepReply() {
    if (!this.reply) return
    const id = this.opener.dataset.recordId
    if (this.bodyTarget.value) this.replies.set(id, { key: this.reply.key, text: this.bodyTarget.value })
    else this.replies.delete(id)
  }

  writeReply() {
    this.actionsTarget.hidden = true
    this.formTarget.hidden = false
    this.bodyTarget.focus({ preventScroll: true })
    this.formTarget.scrollIntoView({ block: "end" })
  }

  cancelReply() {
    this.keepReply()
    this.formTarget.hidden = this.errorTarget.hidden = true
    this.actionsTarget.hidden = false
    this.replyTarget.focus()
  }

  async sendReply(event) {
    event.preventDefault()
    if (!this.reply?.key || this.formTarget.hasAttribute("aria-busy")) return

    const request = this.request = new AbortController()
    const form = this.formTarget
    const payload = new FormData()
    payload.set("reply[body]", this.bodyTarget.value)
    payload.set("reply[submission_key]", this.reply.key)
    this.errorTarget.hidden = true
    form.setAttribute("aria-busy", "true")
    for (const field of form.elements) field.disabled = true
    try {
      const response = await fetch(this.reply.url, {
        method: "POST", body: payload, signal: request.signal,
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" }
      })
      const result = await response.json()
      if (request.signal.aborted) return
      if (!response.ok || !result.notice) {
        if (result.key_used) this.reply.key = null
        this.showError(result.errors?.join("。") || "返信できませんでした。記録を確認してください。")
        return
      }
      this.replies.delete(this.opener.dataset.recordId)
      this.reply = null
      this.bodyTarget.value = ""
      form.hidden = true
      this.noticeTarget.textContent = result.notice + " 書きかけの相談はそのままです。"
      this.noticeTarget.hidden = false
      this.noticeTarget.focus({ preventScroll: true })
      this.element.scrollTop = 0
    } catch {
      if (!request.signal.aborted) this.showError("送信結果を確認できません。通信状態と記録を確認してください。")
    } finally {
      form.removeAttribute("aria-busy")
      for (const field of form.elements) field.disabled = false
      if (this.reply && !this.reply.key) form.querySelector("button[type=submit]").disabled = true
    }
  }

  showError(text) {
    this.errorTarget.textContent = text
    this.errorTarget.hidden = false
    this.errorTarget.focus()
  }
}
