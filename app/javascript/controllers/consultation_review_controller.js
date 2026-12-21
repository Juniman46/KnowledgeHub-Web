import { Controller } from "@hotwired/stimulus"

// Everything except a deliberate "この記録で解決した" stays in this page.
// The history entries contain only navigation state, never draft text.
export default class extends Controller {
  static targets = [
    "form", "suggest", "tools", "feedback", "versions", "originalTitle", "originalBody",
    "recover", "matches", "quoteBox", "source", "results", "return", "caption", "alternatives", "notice"
  ]
  static outlets = ["consultation-reader"]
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
    this.threadChoices = new Map()
    const quoted = this.field("quoted_record_id").value
    if (quoted) this.sources.set(quoted, this.sourceTarget.innerHTML)
    this.pageId = Math.random().toString(36).slice(2)
    this.step(quoted, false, true)
    this.navigate = this.navigate.bind(this)
    window.addEventListener("popstate", this.navigate)
  }

  disconnect() {
    this.request?.abort()
    this.landing?.abort()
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
    const landing = this.prepareLanding()
    let destination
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
      this.noticeTarget.textContent = result.notice || ""
      this.noticeTarget.hidden = !result.notice
      this.suggestTarget.disabled = result.ai
      destination = this.matchesTarget.hidden ? this.feedbackTarget : this.resultsTarget
      this.resultsTarget.setAttribute("aria-label", result.notice || status)
    } catch {
      if (!request.signal.aborted) this.message("提案を取得できませんでした。入力内容は残っています。")
    } finally {
      this.request = null
      this.formTarget.querySelector("fieldset").disabled = false
      if (destination) this.landOn(destination, landing)
      else if (!request.signal.aborted && !landing.signal.aborted) {
        landing.abort()
        this.feedbackTarget.focus()
      }
    }
  }

  // Wait for the iOS keyboard to settle just as in the guided search.
  // If the user starts reading or interacting, never pull the page back.
  prepareLanding() {
    this.landing?.abort()
    const landing = this.landing = new AbortController()
    for (const type of ["pointerdown", "touchstart", "wheel", "keydown"]) {
      window.addEventListener(type, () => landing.abort(), { signal: landing.signal, once: true, passive: true })
    }
    return landing
  }

  landOn(target, landing = this.prepareLanding()) {
    const deadline = performance.now() + 450
    const settle = (now) => {
      if (landing.signal.aborted || !target.isConnected || !target.getClientRects().length) return
      const view = window.visualViewport
      if (view && view.height < document.documentElement.clientHeight / view.scale - 24 && now < deadline) {
        requestAnimationFrame(settle)
        return
      }
      landing.abort()
      target.focus({ preventScroll: true })
      target.scrollIntoView({ block: "start", behavior: "instant" })
    }
    requestAnimationFrame(() => requestAnimationFrame(settle))
  }

  returnToDraft() {
    if (history.state?.consultation?.preview) {
      this.returning = true
      history.back()
    } else {
      this.landOn(this.feedbackTarget.hidden ? this.field("body").parentElement : this.feedbackTarget)
    }
  }

  get draftCaption() {
    const { title, body } = this.current()
    return "下書き　" + (title.trim() || body.trim()).slice(0, 60)
  }

  read({ currentTarget }) {
    const consultation = { ...history.state.consultation, reader: currentTarget.dataset.recordId,
      replying: currentTarget.hasAttribute("data-reader-reply") }
    history.pushState({ consultation }, "")
    this.consultationReaderOutlet.show(currentTarget, this.draftCaption)
  }

  closeReader(event) {
    event.preventDefault()
    if (this.closing) return
    this.closing = event.currentTarget.dataset.next || "back"
    history.back()
  }

  leaveReader() {
    const reader = this.consultationReaderOutlet
    const currentTarget = reader.opener
    reader.hide()
    const next = this.closing
    this.closing = null
    if (next === "draft") this.returnToDraft()
    if (next === "quote") this.quote({ currentTarget })
    if (next === "resolve") this.resolve({ currentTarget })
  }

  displayVersions() {
    this.originalTitleTarget.textContent = this.versions.original.title
    this.originalBodyTarget.textContent = this.versions.original.body
    this.versionsTarget.hidden = false
    this.recoverTarget.hidden = !this.versions.edited
  }

  remember(event) {
    if (event.target.name === "group_with_source") {
      this.threadChoices.set(this.field("quoted_record_id").value, event.target.checked)
      return
    }
    if (![this.field("body"), this.field("title")].includes(event.target)) return
    if (!this.captionTarget.hidden) this.captionTarget.textContent = this.draftCaption
    if (!this.versions.proposed) return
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
    if (!this.captionTarget.hidden) this.captionTarget.textContent = this.draftCaption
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
    this.landOn(this.quoteBoxTarget)
  }

  unquote() {
    this.showQuote("")
    this.step("", false, true)
    this.message("引用を外しました。補足は投稿されません。")
    this.landOn(this.resultsTarget)
  }

  showQuote(id) {
    const supplement = this.field("consultation_supplement")
    const previous = this.field("quoted_record_id").value
    this.notes ||= new Map()
    if (previous) this.notes.set(previous, supplement.value)
    this.field("quoted_record_id").value = id
    this.sourceTarget.innerHTML = this.sources.get(id) || ""
    this.matchesTarget.hidden = !!id
    this.noticeTarget.hidden = !!id || !this.noticeTarget.textContent
    this.quoteBoxTarget.hidden = !id
    supplement.disabled = !id
    supplement.value = this.notes.get(id) || ""
    this.updateActions()
  }

  updateActions() {
    const candidate = !this.matchesTarget.hidden && this.matchesTarget.querySelector("[data-match-id]")
    const active = !this.matchesTarget.hidden && this.matchesTarget.hasChildNodes()
    this.captionTarget.hidden = this.returnTarget.hidden = !active
    this.captionTarget.textContent = this.draftCaption
    this.resultsTarget.classList.toggle("has-matches", active)
    this.confirmButton.value = candidate ? "引用せずに投稿へ進む" : "投稿内容を確認"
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
    const group = this.element.querySelector("#group_with_source")
    if (group) group.checked = this.threadChoices.get(this.field("quoted_record_id").value) ?? true
    // Avoid showing the same choices twice after the user explicitly skipped them.
    const alternatives = this.alternativesTarget
    const panel = alternatives.querySelector('[data-consultation-photo-target="matches"]')
    const count = panel.querySelectorAll("[data-match-id]").length
    const summary = alternatives.querySelector("summary")
    alternatives.hidden = !panel.innerHTML.trim() || panel.innerHTML === this.matchesTarget.innerHTML
    alternatives.open = !count
    summary.hidden = !count
    summary.textContent = count ? `似た相談が${count}件あります。記録を確認する` : ""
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
    // Turbo replaces every popped entry it doesn't own. Restore our state
    // even when merely closing a reader, or the next Back reloads the form.
    history.replaceState({ consultation: state }, "")
    if (state.reader) {
      const opener = Array.from(this.element.querySelectorAll("[data-reader-url]")).find(button =>
        button.dataset.recordId === state.reader && button.hasAttribute("data-reader-reply") === state.replying &&
        button.getClientRects().length)
      if (opener) this.consultationReaderOutlet.show(opener, this.draftCaption)
      return
    }
    if (this.consultationReaderOutlet.element.open) {
      this.leaveReader()
      return
    }
    // Stay on the same document, preserving the file selection and manual edits.
    this.dispatch("edit")
    this.showQuote(state.id)
    if (state.preview) this.formTarget.requestSubmit()
    if (this.returning) {
      this.returning = false
      this.returnToDraft()
    }
  }
}
