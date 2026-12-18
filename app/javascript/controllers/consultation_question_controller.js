import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["body", "toggle"]

  connect() {
    this.measure = () => {
      const body = this.bodyTarget
      if (!body.clientWidth) return

      const expanded = this.toggleTarget.getAttribute("aria-expanded") === "true"
      body.classList.add("is-clamped")
      const overflows = body.scrollHeight > body.clientHeight || body.scrollWidth > body.clientWidth
      this.toggleTarget.hidden = !overflows
      this.showFullText(overflows && expanded)
    }

    this.observer = new ResizeObserver(this.measure)
    this.observer.observe(this.bodyTarget)
    document.fonts?.addEventListener("loadingdone", this.measure)
    this.measure()
  }

  disconnect() {
    this.observer.disconnect()
    document.fonts?.removeEventListener("loadingdone", this.measure)
  }

  toggle() {
    this.showFullText(this.toggleTarget.getAttribute("aria-expanded") !== "true")
  }

  showFullText(expanded) {
    this.bodyTarget.classList.toggle("is-clamped", !expanded && !this.toggleTarget.hidden)
    this.toggleTarget.setAttribute("aria-expanded", String(expanded))
    this.toggleTarget.textContent = expanded ? "閉じる" : "全文を読む"
  }
}
