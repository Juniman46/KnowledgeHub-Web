import { Controller } from "@hotwired/stimulus"

// Everything except a deliberate "この記録で解決した" stays in this page.
// The history entries contain only navigation state, never draft text.
export default class extends Controller {
  static targets = [
    "form", "suggest", "tools", "feedback", "versions", "originalTitle", "originalBody",
    "recover", "matches", "quoteBox", "source"
  ]
  static values = { url: String, resolutions: String, draft: Object }

  connect() {
    this.toolsTarget.hidden = false
    this.confirmButton = this.formTarget.querySelector('input[type="submit"]')
    this.versions = {}
    for (const name of ["original", "proposed", "edited"]) {
      const body = this.draftValue[name + "_body"]
      if (body) this.versions[name] = { title: this.draftValue[name + "_title"] || "", body }
    }
    if (this.versions.proposed && this.versions.original) this.displayVersions()
    this.sources = new Map()
    const quoted = this.field("quoted_record_id").value
    if (quoted) this.sources.set(quoted, this.sourceTarget.innerHTML)
    this.pageId = Math.random().toString(36).slice(2)
    this.step(quoted, false, true)
    this.navigate = this.navigate.bind(this)
    window.addEventListener("popstate", this.navigate)
  }

  disconnect() {
    this.request?.abort()
    window.removeEventListener("popstate", this.navigate)
  }

  field(name) { return this.formTarget.elements.namedItem("consultation[" + name + "]") }

  current() { return { title: this.field("title").value, body: this.field("body").value } }

  message(text) {
    this.feedbackTarget.textContent = text
    this.feedbackTarget.hidden = false
  }

  async suggest() {
    if (this.request || !this.formTarget.reportValidity()) return
    const fields = new FormData(this.formTarget)
    fields.set("use_ai", this.suggestTarget.dataset.allowAi)
    const before = this.current()
    const request = this.request = new AbortController()
    this.formTarget.querySelector("fieldset").disabled = true
    this.message("似た相談を探しています…")
    try {
      const response = await fetch(this.urlValue, {
        method: "POST", signal: request.signal, body: fields, headers: { Accept: "application/json" }
      })
      const result = await response.json()
      if (request.signal.aborted) return
      if (!response.ok) {
        this.message(result.errors?.join("。") || "相談文とカテゴリを確認してください。")
        return
      }
      this.versions.original ||= before
      this.versions.proposed = { title: result.title, body: result.body }
      this.displayVersions()
      this.apply(this.versions.proposed)
      this.matchesTarget.innerHTML = result.matches
      this.updateActions()
      const status = result.ai ? "相談が整いました。内容を確認し、自由に手直ししてください。" :
        "本文はそのままです。表題と似た相談を確認してください。"
      this.message(result.notice || status)
      this.suggestTarget.disabled = result.ai
    } catch {
      if (!request.signal.aborted) this.message("提案を取得できませんでした。入力内容は残っています。")
    } finally {
      this.request = null
      this.formTarget.querySelector("fieldset").disabled = false
      if (!request.signal.aborted) this.feedbackTarget.focus()
    }
  }

  displayVersions() {
    this.originalTitleTarget.textContent = this.versions.original.title
    this.originalBodyTarget.textContent = this.versions.original.body
    this.versionsTarget.hidden = false
    this.recoverTarget.hidden = !this.versions.edited
  }

  remember(event) {
    if (!this.versions.proposed || ![this.field("body"), this.field("title")].includes(event.target)) return
    this.versions.edited = this.current()
    this.recoverTarget.hidden = true
    if (event.target === this.field("body")) this.suggestTarget.disabled = false
  }

  select({ params: { version } }) {
    const chosen = version === "title" ?
      { ...this.versions.original, title: this.versions.proposed.title } : this.versions[version]
    this.apply(chosen)
    this.versionsTarget.querySelector("details").open = false
    this.message({ title: "表題のみ採用しました。", original: "原文に戻しました。",
      edited: "手直しした文章に戻しました。", proposed: "提案に戻しました。" }[version])
    this.feedbackTarget.focus()
  }

  apply(version) {
    this.field("title").value = version.title
    this.field("body").value = version.body
    this.suggestTarget.disabled = false
    this.recoverTarget.hidden = !this.versions.edited || version === this.versions.edited
  }

  quote({ currentTarget }) {
    const card = currentTarget.closest("[data-match-id]")
    const id = card.dataset.matchId
    this.sources.set(id, card.querySelector("h3").outerHTML + card.querySelector(".consultation-citation").outerHTML)
    const preview = history.state?.consultation?.preview
    if (preview) {
      this.matchesTarget.innerHTML = card.closest("aside").outerHTML
      this.dispatch("edit")
    }
    this.showQuote(id)
    this.step(id, false, preview)
    this.quoteBoxTarget.scrollIntoView({ block: "nearest" })
  }

  unquote() {
    this.showQuote("")
    this.step("", false, true)
    this.message("引用を外しました。補足は投稿されません。")
    this.matchesTarget.scrollIntoView({ block: "nearest" })
  }

  showQuote(id) {
    const supplement = this.field("consultation_supplement")
    const previous = this.field("quoted_record_id").value
    this.notes ||= new Map()
    if (previous) this.notes.set(previous, supplement.value)
    this.field("quoted_record_id").value = id
    this.sourceTarget.innerHTML = this.sources.get(id) || ""
    this.matchesTarget.hidden = !!id
    this.quoteBoxTarget.hidden = !id
    supplement.disabled = !id
    supplement.value = this.notes.get(id) || ""
    this.updateActions()
  }

  updateActions() {
    const candidate = !this.matchesTarget.hidden && this.matchesTarget.querySelector("[data-match-id]")
    this.confirmButton.value = candidate ? "引用せずに確認する" : "投稿内容を確認"
  }

  async resolve({ currentTarget }) {
    if (this.request || !this.formTarget.reportValidity()) return
    const id = currentTarget.closest("[data-match-id]").dataset.matchId
    const fields = new FormData(this.formTarget)
    fields.set("record_id", id)
    for (const [name, version] of Object.entries(this.versions)) {
      fields.set("consultation[" + name + "_title]", version.title)
      fields.set("consultation[" + name + "_body]", version.body)
    }
    if (this.notes?.has(id)) fields.set("consultation[consultation_supplement]", this.notes.get(id))
    fields.set("consultation[had_photo]", this.element.querySelector("#consultation-photo").files.length ? "1" : "0")
    const request = this.request = new AbortController()
    this.formTarget.querySelector("fieldset").disabled = true
    currentTarget.disabled = true
    try {
      const response = await fetch(this.resolutionsValue, {
        method: "POST", body: fields, signal: request.signal, headers: { Accept: "application/json" }
      })
      if (!response.ok) throw new Error()
      const { path } = await response.json()
      if (!request.signal.aborted) window.location.assign(path)
    } catch {
      if (request.signal.aborted) return
      this.request = null
      this.formTarget.querySelector("fieldset").disabled = false
      currentTarget.disabled = false
      if (history.state?.consultation?.preview) {
        this.dispatch("edit")
        this.step(this.field("quoted_record_id").value, false, true)
      }
      this.message("解決を保存できませんでした。下書きは残っています。解決履歴と引用元を確認してください。")
      this.feedbackTarget.focus()
    }
  }

  preview() {
    // Avoid showing the same choices twice after the user explicitly skipped them.
    const panel = this.element.querySelector('[data-consultation-photo-target="matches"]')
    panel.hidden = !this.matchesTarget.hidden && panel.innerHTML === this.matchesTarget.innerHTML
    if (!history.state?.consultation?.preview) this.step(this.field("quoted_record_id").value, true)
  }

  step(id, preview, replace = false) {
    const consultation = { page: this.pageId, id, preview }
    // Only Turbo visits should carry Turbo's restoration key. Reusing it would
    // trigger an extra GET and discard the current draft on browser back.
    history[replace ? "replaceState" : "pushState"]({ consultation }, "")
  }

  navigate(event) {
    const state = event.state?.consultation
    if (state?.page !== this.pageId) return
    // Stay on the same document, preserving the file selection and manual edits.
    this.step(state.id, state.preview, true)
    this.dispatch("edit")
    this.showQuote(state.id)
    if (state.preview) this.formTarget.requestSubmit()
  }
}
