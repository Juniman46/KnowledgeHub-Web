import { Controller } from "@hotwired/stimulus"

let pendingSearchPath

export default class extends Controller {
  connect() {
    this.listeners = new AbortController()
    const { signal } = this.listeners
    this.element.addEventListener("turbo:click", this.rememberLink, { signal })
    this.element.addEventListener("turbo:submit-start", this.rememberForm, { signal })
    document.addEventListener("turbo:visit", this.checkVisit, { signal })
    document.addEventListener("turbo:load", this.present, { signal })
    this.present()
  }

  disconnect() {
    this.listeners.abort()
    cancelAnimationFrame(this.frame)
  }

  rememberLink = (event) => {
    const trigger = event.target.closest('a[data-record-search-trigger="true"]')
    pendingSearchPath = trigger ? new URL(event.detail.url).pathname : null
  }

  rememberForm = (event) => {
    const form = event.target
    const isSearch = form.elements.q?.value.trim() || form.elements.from_trial_result?.value === "1"
    pendingSearchPath = isSearch ? form.dataset.recordSearchPath : null
  }

  checkVisit = (event) => {
    if (event.detail.action === "restore" || new URL(event.detail.url).pathname !== pendingSearchPath) {
      pendingSearchPath = null
    }
  }

  present = () => {
    if (!this.element.isConnected || location.pathname !== pendingSearchPath) return

    const target = this.element.querySelector('[data-record-search-landing="priority"]') ||
      this.element.querySelector("[data-record-search-landing]")
    if (!target) return

    pendingSearchPath = null
    const interaction = new AbortController()
    this.listeners.signal.addEventListener("abort", () => interaction.abort(), { once: true })
    for (const type of ["pointerdown", "touchstart", "wheel", "keydown"]) {
      this.element.addEventListener(type, () => interaction.abort(), { once: true, passive: true, signal: interaction.signal })
    }

    const deadline = performance.now() + 450
    const settle = (now) => {
      if (interaction.signal.aborted) return

      const viewport = window.visualViewport
      const contracted = viewport && viewport.height < document.documentElement.clientHeight / viewport.scale - 24
      if (contracted && now < deadline) {
        this.frame = requestAnimationFrame(settle)
        return
      }

      interaction.abort()
      target.focus({ preventScroll: true })
      target.scrollIntoView({ block: "start", behavior: "instant" })
    }
    // Wait until Turbo has restored scroll and a soft keyboard has had time to close.
    this.frame = requestAnimationFrame(() => { this.frame = requestAnimationFrame(settle) })
  }
}
