import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["skip"]
  static values = { key: String, duration: { type: Number, default: 720 } }

  connect() {
    this.motion = window.matchMedia("(prefers-reduced-motion: reduce)")
    this.storageKey = `trial-narration/${this.keyValue}`
    const firstLine = this.element.querySelector("[data-trial-line]")
    if (!firstLine || this.motion.matches || !window.IntersectionObserver || this.seen()) return

    this.events = new AbortController()
    const { signal } = this.events
    this.observer = new IntersectionObserver(this.observe)
    this.observer.observe(firstLine)
    this.element.addEventListener("click", this.handleClick, { signal })
    window.addEventListener("keydown", this.handleKey, { signal })
    this.motion.addEventListener?.("change", this.handleMotion, { signal })
    if (this.hasSkipTarget) this.skipTarget.addEventListener("click", this.skip, { signal })
    this.element.dataset.trialNarrationState = "waiting"
  }

  disconnect() {
    this.finish()
  }

  seen() {
    try {
      return localStorage.getItem(this.storageKey) === "1"
    } catch {
      // Leave text visible when browser storage is unavailable.
      return true
    }
  }

  remember() {
    try {
      localStorage.setItem(this.storageKey, "1")
      return true
    } catch {
      return false
    }
  }

  observe = ([entry]) => {
    clearTimeout(this.startTimer)
    this.inView = entry.isIntersecting
    if (this.inView) {
      // Give the search landing scroll time to settle before revealing the text.
      this.startTimer = setTimeout(this.play, 120)
    }
  }

  play = () => {
    if (!this.inView || this.motion.matches || this.seen() || !this.remember()) {
      this.finish()
      return
    }

    this.observer.disconnect()
    this.element.dataset.trialNarrationState = "playing"
    if (this.hasSkipTarget) this.skipTarget.hidden = false
    this.endTimer = setTimeout(this.finish, this.durationValue)
  }

  handleClick = (event) => {
    if (!event.target.closest("a, button, input, summary, select, textarea, label")) this.skip()
  }

  handleKey = (event) => {
    if (event.key === "Escape" && this.inView) this.skip()
  }

  handleMotion = () => {
    if (this.motion.matches) this.skip()
  }

  skip = () => {
    this.remember()
    this.finish()
  }

  finish = () => {
    clearTimeout(this.startTimer)
    clearTimeout(this.endTimer)
    this.observer?.disconnect()
    this.events?.abort()
    delete this.element.dataset.trialNarrationState
    if (this.hasSkipTarget) {
      if (document.activeElement === this.skipTarget && this.element.isConnected) this.element.focus({ preventScroll: true })
      this.skipTarget.hidden = true
    }
  }
}
