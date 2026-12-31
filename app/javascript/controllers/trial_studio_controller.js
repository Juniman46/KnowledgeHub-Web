import { Controller } from "@hotwired/stimulus"

// The example reader never navigates the page or serializes its forms.
// Closing it discards the sample-only reactions and restores the original editor.
export default class extends Controller {
  static targets = ["launcher", "dialog", "content"]
  static values = { url: String }

  connect() {
    this.dialogTarget.addEventListener("close", this.reset)
    this.launcherTarget.hidden = false
    document.addEventListener("turbo:before-cache", this.beforeCache)
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.beforeCache)
    this.dialogTarget.removeEventListener("close", this.reset)
    this.beforeCache()
  }

  beforeCache = () => {
    this.close()
    this.reset()
  }

  reset = () => {
    this.request?.abort()
    this.contentTarget.replaceChildren()
    this.cards = []
    this.examples = null
    this.previousTop = 0
    this.returnCard = null
  }

  async open(event) {
    const example = event.currentTarget.dataset.example
    this.reset()
    this.dialogTarget.showModal()
    const request = this.request = new AbortController()
    this.contentTarget.textContent = "投稿例を読み込んでいます…"
    try {
      const response = await fetch(this.urlValue, {
        headers: { Accept: "text/html" }, cache: "no-store", mode: "same-origin",
        redirect: "error", signal: request.signal
      })
      if (!response.ok) throw new Error("Trial unavailable")
      const doc = new DOMParser().parseFromString(await response.text(), "text/html")
      const board = doc.querySelector("[data-trial-board]")
      if (!board) throw new Error("No examples")
      if (request.signal.aborted) return

      this.contentTarget.replaceChildren(board)
      this.cards = Array.from(board.querySelectorAll(".trial-card"))
      this.examples = new Map(Array.from(board.querySelectorAll(".trial-detail"), el => [el.dataset.id, el]))
      if (this.examples.has(example)) this.show(example)
      else this.list()
    } catch {
      if (request.signal.aborted) return
      this.contentTarget.textContent = "投稿例を読み込めませんでした。いったん閉じて、もう一度お試しください。"
    }
  }

  close() {
    this.find(".trial-zoom[open]")?.close()
    this.dialogTarget.close()
  }

  find(selector) {
    return this.contentTarget.querySelector(selector)
  }

  select(attribute, button) {
    this.contentTarget.querySelectorAll(`[data-${attribute}]`).forEach(el => {
      el.setAttribute("aria-pressed", String(el === button))
    })
  }

  sort(event) {
    this.select("sort", event.currentTarget)
    const rows = [...this.cards]
    if (event.currentTarget.dataset.sort === "title") {
      const title = row => row.querySelector(".trial-title").textContent
      rows.sort((a, b) => title(a).localeCompare(title(b), "ja"))
    }
    this.find("[data-trial-cards]").append(...rows)
  }

  category(event) {
    this.select("category", event.currentTarget)
    this.filter()
  }

  search(event) {
    if (event.isComposing || event.keyCode === 229) return
    event.preventDefault()
    this.filter()
  }

  clear() {
    this.find("input").value = ""
    this.select("category", this.find('[data-category=""]'))
    this.filter()
  }

  filter(event) {
    if (event?.isComposing) return

    const normalize = value => value.normalize("NFKC").toLowerCase()
    const category = this.find('[data-category][aria-pressed="true"]').dataset.category
    const term = normalize(this.find("input").value.trim())
    const words = term.split(/\s+/)
    let count = 0
    this.cards.forEach(card => {
      const content = normalize(this.examples.get(card.dataset.id).textContent)
      card.hidden = (category && card.dataset.kind !== category) || !words.every(word => content.includes(word))
      if (!card.hidden) count++
    })
    this.find("[data-trial-count]").textContent = `投稿例 ${count}件`
    this.find("[data-trial-none]").hidden = count > 0
    this.find("[data-trial-clear]").hidden = !term && !category
  }

  read(event) {
    this.previousTop = this.dialogTarget.scrollTop
    this.returnCard = event.currentTarget.closest(".trial-card")
    this.show(this.returnCard.dataset.id)
  }

  show(id) {
    this.find("[data-trial-index]").hidden = true
    this.find("[data-trial-reader]").hidden = false
    this.examples.forEach((el, key) => { el.hidden = key !== id })

    const visible = Array.from(this.contentTarget.querySelectorAll(".trial-card:not([hidden])"))
    const index = visible.findIndex(card => card.dataset.id === id)
    const next = this.find("[data-trial-next]")
    next.hidden = visible.length < 2
    if (!next.hidden) {
      const card = visible[(index + 1) % visible.length]
      next.dataset.id = card.dataset.id
      next.querySelector("strong").textContent = card.querySelector(".trial-title").textContent
    }
    this.examples.get(id).querySelector("h3").focus({ preventScroll: true })
    this.dialogTarget.scrollTop = 0
  }

  next(event) {
    this.show(event.currentTarget.dataset.id)
  }

  list() {
    this.find("[data-trial-reader]").hidden = true
    this.find("[data-trial-index]").hidden = false
    const target = this.returnCard?.querySelector(".trial-title") || this.find("h2")
    target.focus({ preventScroll: true })
    this.dialogTarget.scrollTop = this.previousTop
  }

  zoom(event) {
    const img = event.currentTarget.querySelector("img")
    const viewer = this.find(".trial-zoom")
    const full = viewer.querySelector("img")
    full.src = img.src
    full.alt = img.alt
    viewer.showModal()
  }

  unzoom() {
    this.find(".trial-zoom").close()
  }

  react(event) {
    const button = event.currentTarget
    const pressed = button.getAttribute("aria-pressed") !== "true"
    const count = Number(button.querySelector("span").textContent) + (pressed ? 1 : -1)
    this.contentTarget.querySelectorAll("[data-reaction]").forEach(other => {
      if (other.dataset.reaction !== button.dataset.reaction) return
      other.setAttribute("aria-pressed", String(pressed))
      other.querySelector("span").textContent = count
    })
  }
}
