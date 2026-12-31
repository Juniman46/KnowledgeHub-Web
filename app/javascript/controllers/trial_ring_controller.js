import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["preview", "conversation", "arrangement", "result"]
  static values = { key: String }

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
      this.frame = requestAnimationFrame(() => this.showIfNeeded(this.conversationTarget))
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

    const first = this.remember()
    if (!first || this.motion.matches) {
      this.frame = requestAnimationFrame(() => this.showIfNeeded(this.resultTarget))
      return
    }

    this.element.classList.add("is-revealing")
    this.followResult = true
    this.interaction = new AbortController()
    const { signal } = this.interaction
    for (const eventName of ["wheel", "touchmove", "pointerdown", "keydown"]) {
      window.addEventListener(eventName, this.cancelFollow, { passive: true, signal })
    }
    this.timer = setTimeout(() => {
      const follow = this.followResult
      this.stop()
      if (follow) this.showIfNeeded(this.resultTarget)
    }, 1000)
  }

  showConversation(event) {
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return

    event.preventDefault()
    this.stop()
    this.conversationTarget.focus({ preventScroll: true })
    this.conversationTarget.scrollIntoView({ block: "start", behavior: "instant" })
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
    this.followResult = false
  }

  stop = () => {
    cancelAnimationFrame(this.frame)
    clearTimeout(this.timer)
    this.interaction?.abort()
    this.element.classList.remove("is-revealing")
  }

  showIfNeeded(target) {
    if (!target.isConnected || !this.previewTarget.open) return
    if (target === this.resultTarget && !this.arrangementTarget.open) return

    const { top, bottom } = target.getBoundingClientRect()
    const viewportTop = window.visualViewport?.offsetTop ?? 0
    const viewportBottom = viewportTop + (window.visualViewport?.height ?? window.innerHeight)
    if (top < viewportTop || bottom > viewportBottom) target.scrollIntoView({ block: "start", behavior: "instant" })
  }

  remember() {
    const key = `narehub-trial-ring/${this.keyValue}`
    try {
      if (localStorage.getItem(key)) return false

      localStorage.setItem(key, "1")
      return true
    } catch {
      return false
    }
  }
}
