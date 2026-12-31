import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["skip"]
  static values = { key: String, duration: { type: Number, default: 720 } }

  connect() {
    this.motion = window.matchMedia("(prefers-reduced-motion: reduce)")
    this.storageKey = `trial-narration/${this.keyValue}`
    const lines = this.element.querySelectorAll("[data-trial-line]")
    const firstLine = lines[0]
    if (!firstLine || this.motion.matches || !window.IntersectionObserver || this.seen() || !this.storageIsWritable()) return

    this.firstLine = firstLine
    this.lastLine = lines[lines.length - 1]
    this.events = new AbortController()
    const { signal } = this.events
    this.observer = new IntersectionObserver(this.observe)
    this.observer.observe(firstLine)
    this.observer.observe(this.element)
    this.element.addEventListener("click", this.handleClick, { signal })
    this.element.addEventListener("animationend", this.handleAnimationEnd, { signal })
    document.addEventListener("turbo:before-cache", this.finish, { signal })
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

  storageIsWritable() {
    const probe = `${this.storageKey}/probe`
    try {
      localStorage.setItem(probe, "1")
      localStorage.removeItem(probe)
      return true
    } catch {
      return false
    }
  }

  observe = (entries) => {
    for (const entry of entries) {
      if (entry.target === this.firstLine) this.inView = entry.isIntersecting
      if (entry.target === this.element) this.sceneInView = entry.isIntersecting
    }
    clearTimeout(this.startTimer)
    if (this.inView) {
      // Give the search landing scroll time to settle before revealing the text.
      this.startTimer = setTimeout(this.play, 120)
    } else if (this.sceneInView && this.firstLine.getBoundingClientRect().bottom <= (window.visualViewport?.offsetTop || 0)) {
      // A restored position or a quick scroll can land below the first line.
      this.skip()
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
    // Prefer the actual end of the last CSS animation. The timer also restores
    // fully visible text if a browser does not emit that event.
    this.endTimer = setTimeout(this.finish, this.durationValue + 120)
  }

  handleAnimationEnd = (event) => {
    if (event.target === this.lastLine && this.element.dataset.trialNarrationState === "playing") this.finish()
  }

  handleClick = (event) => {
    if (!event.target.closest?.("a, button, input, summary, select, textarea, label")) this.skip()
  }

  handleKey = (event) => {
    if (event.key === "Escape" && (this.inView || this.sceneInView)) this.skip()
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
