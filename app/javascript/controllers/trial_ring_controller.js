import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["preview", "conversation", "arrangement", "result"]
  static values = { key: String, terminologyUrl: String }

  connect() {
    this.previewOpen = this.previewTarget.open
    this.arrangementOpen = this.arrangementTarget.open
    this.motion = matchMedia("(prefers-reduced-motion: reduce)")
    this.motion.addEventListener?.("change", this.stop)
    document.addEventListener("turbo:before-cache", this.stop)
  }

  disconnect() {
    this.stop()
    this.motion.removeEventListener?.("change", this.stop)
    document.removeEventListener("turbo:before-cache", this.stop)
  }

  previewChanged(event) {
    if (event.target !== this.previewTarget || this.previewTarget.open === this.previewOpen) return

    this.previewOpen = this.previewTarget.open
    if (this.previewOpen) {
      this.dispatch("opened")
      if (this.remember("conversation")) this.positionAfterLayout(() => this.showConversationIfNeeded())
    } else {
      this.stop()
    }
  }

  arrangementChanged(event) {
    if (event.target !== this.arrangementTarget || this.arrangementTarget.open === this.arrangementOpen) return

    this.arrangementOpen = this.arrangementTarget.open
    if (!this.arrangementOpen || !this.previewTarget.open) {
      this.stop()
      return
    }

    this.stop()
    for (const step of document.querySelectorAll("[data-trial-progress-polish]")) step.textContent = "② 整う"
    this.acknowledgeTerminology()
    const first = this.remember()
    if (!first || this.motion.matches) {
      this.positionAfterLayout(() => this.showResultIfNeeded())
      return
    }

    this.element.classList.add("is-revealing")
    this.listenForPositionInterruption()
    this.timer = setTimeout(() => {
      const follow = this.followPosition
      this.stop()
      if (follow) this.showResultIfNeeded()
    }, 1000)
  }

  async acknowledgeTerminology() {
    if (!this.hasTerminologyUrlValue || this.terminologyAcknowledged || this.terminologyPending) return

    this.terminologyPending = true
    try {
      const response = await fetch(this.terminologyUrlValue, {
        method: "POST",
        mode: "same-origin",
        headers: { "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" },
        keepalive: true
      })
      this.terminologyAcknowledged = response.status === 204
    } catch {
      // The explanation and the practice link still work if saving fails.
    } finally {
      this.terminologyPending = false
    }
  }

  positionAfterLayout(position) {
    this.listenForPositionInterruption()
    this.frame = requestAnimationFrame(() => {
      this.interaction.abort()
      if (this.followPosition) position()
    })
  }

  listenForPositionInterruption() {
    this.interaction?.abort()
    this.interaction = new AbortController()
    this.followPosition = true
    const { signal } = this.interaction
    for (const eventName of ["wheel", "touchmove", "pointerdown", "keydown"]) {
      window.addEventListener(eventName, this.cancelFollow, { passive: true, signal })
    }
  }

  showConversation(event) {
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return

    event.preventDefault()
    this.stop()
    this.conversationTarget.focus({ preventScroll: true })
    this.showIfNeeded(this.conversationTarget, this.conversationTarget, true)
  }

  skipText(event) {
    if (event.target.closest("a, button, summary, input, textarea, select")) return

    this.skip()
  }

  skip(event) {
    if (!this.element.classList.contains("is-revealing")) return

    event?.preventDefault()
    this.stop()
    if (event?.type === "click" && event.detail === 0) this.resultTarget.focus()
  }

  cancelFollow = () => {
    this.followPosition = false
  }

  stop = () => {
    cancelAnimationFrame(this.frame)
    clearTimeout(this.timer)
    this.interaction?.abort()
    this.followPosition = false
    this.element.classList.remove("is-revealing")
  }

  showConversationIfNeeded() {
    if (!this.element.isConnected || !this.previewTarget.open) return

    const summary = this.arrangementTarget.querySelector(":scope > summary")
    this.showIfNeeded(this.conversationTarget, summary)
  }

  showResultIfNeeded() {
    if (!this.element.isConnected || !this.previewTarget.open || !this.arrangementTarget.open) return

    this.showIfNeeded(this.resultTarget, this.resultTarget.nextElementSibling)
  }

  showIfNeeded(first, last, align = false) {
    const { offsetTop = 0, height = window.innerHeight } = window.visualViewport || {}
    const top = offsetTop + (Number.parseFloat(getComputedStyle(first).scrollMarginTop) || 12)
    const bottom = offsetTop + height - 12
    const firstTop = first.getBoundingClientRect().top
    if (align || firstTop < top || last.getBoundingClientRect().bottom > bottom) {
      window.scrollBy({ top: Math.round(firstTop - top), behavior: "instant" })
    }
  }

  remember(section) {
    const key = `narehub-trial-ring/${this.keyValue}${section ? `/${section}` : ""}`
    try {
      if (localStorage.getItem(key)) return false

      localStorage.setItem(key, "1")
      return true
    } catch {
      return false
    }
  }
}
