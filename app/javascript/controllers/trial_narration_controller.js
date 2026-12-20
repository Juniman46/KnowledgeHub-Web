import { Controller } from "@hotwired/stimulus"

const MANUAL_KEYS = ["Tab", "ArrowUp", "ArrowDown", "PageUp", "PageDown", "Home", "End", " "]
const VIEWPORT_MARGIN = 12
const restoredPage = performance.getEntriesByType("navigation")[0]?.type === "back_forward" ? location.href : null
let restoredUrl

document.addEventListener("turbo:visit", ({ detail }) => {
  restoredUrl = detail.action === "restore" ? detail.url : null
})

export default class extends Controller {
  static targets = ["skip", "arrival", "next"]
  static values = {
    key: String,
    duration: { type: Number, default: 720 },
    preview: String,
    previewDelay: { type: Number, default: 0 },
    nextDelay: { type: Number, default: 0 },
    nextDuration: Number,
    cue: String,
    autoStart: Boolean
  }

  connect() {
    this.motion = window.matchMedia("(prefers-reduced-motion: reduce)")
    this.storageKey = `trial-narration/${this.keyValue}`
    const lines = this.element.querySelectorAll("[data-trial-line]")
    this.firstLine = lines[0]
    this.lastLine = lines[lines.length - 1]
    this.cue = this.element.querySelector(this.hasCueValue ? this.cueValue : "[data-trial-narration-cue]")
    if (!this.firstLine || this.motion.matches || this.restoring() || this.seen() || !this.storageIsWritable()) return
    if (!this.autoStartValue && !window.IntersectionObserver) return

    this.preview = this.hasPreviewValue ? document.querySelector(this.previewValue) : this.firstLine
    if (!this.preview) return

    this.events = new AbortController()
    const { signal } = this.events
    this.element.addEventListener("animationend", this.handleAnimationEnd, { signal })
    this.element.addEventListener("animationstart", this.handleAnimationStart, { signal })
    this.element.addEventListener("click", this.handleClick, { signal })
    this.element.addEventListener("focusin", this.handleFocus, { signal })
    if (this.hasSkipTarget) {
      this.skipTarget.addEventListener("click", this.skip, { signal })
      this.skipTarget.hidden = false
    }
    for (const name of ["turbo:before-cache", "turbo:before-render"]) {
      document.addEventListener(name, this.finish, { signal })
    }
    window.addEventListener("pagehide", this.finish, { signal })
    window.addEventListener("keydown", this.handleKey, { signal })
    this.motion.addEventListener?.("change", this.handleMotion, { signal })
    document.addEventListener("visibilitychange", this.handleVisibility, { signal })
    if (this.hasArrivalTarget || this.hasNextTarget) {
      for (const name of ["pointerdown", "touchstart", "wheel"]) {
        window.addEventListener(name, this.handleManual, { passive: true, signal })
      }
    }

    this.element.dataset.trialNarrationState = "waiting"
    if (this.autoStartValue) {
      this.frame = requestAnimationFrame(() => this.begin())
      return
    }

    // Check the visual viewport as well as the layout viewport used by IntersectionObserver.
    this.observer = new IntersectionObserver(this.observe, { threshold: [0, .5, 1] })
    this.observer.observe(this.preview)
    window.visualViewport?.addEventListener("resize", this.observe, { signal })
    window.visualViewport?.addEventListener("scroll", this.observe, { signal })
    window.addEventListener("scroll", this.observe, { passive: true, signal })
  }

  disconnect() {
    this.finish()
  }

  restoring() {
    if (restoredUrl === location.href || restoredPage === location.href) return true

    // The plant link deliberately lands on the already readable conclusion.
    return this.element.closest("#trial-ending") && location.hash === "#trial-ending"
  }

  seen() {
    try {
      return localStorage.getItem(this.storageKey) === "1"
    } catch {
      return true
    }
  }

  remember() {
    try {
      localStorage.setItem(this.storageKey, "1")
    } catch {
      // The text is already visible when storage becomes unavailable.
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

  viewport() {
    const view = window.visualViewport
    const top = view?.offsetTop ?? 0
    const height = view?.height ?? window.innerHeight
    return { top: top + VIEWPORT_MARGIN, bottom: top + height - VIEWPORT_MARGIN, height }
  }

  fits(target, viewport = this.viewport(), tolerance = 2) {
    const { top, bottom, height } = target.getBoundingClientRect()
    const visibleHeight = Math.min(bottom, viewport.bottom) - Math.max(top, viewport.top)
    const requiredHeight = Math.min(height, viewport.bottom - viewport.top)
    return height > 0 && visibleHeight >= Math.max(requiredHeight - tolerance, requiredHeight * .8)
  }

  inView(target) {
    const { top, bottom } = target.getBoundingClientRect()
    const viewport = this.viewport()
    return top < viewport.bottom && bottom > viewport.top
  }

  observe = () => {
    if (this.started || !this.events || this.events.signal.aborted) return

    clearTimeout(this.timer)
    if (this.fits(this.preview, this.viewport(), VIEWPORT_MARGIN + 2)) {
      this.timer = setTimeout(() => this.begin(), 150)
    } else if (this.inView(this.element) && this.preview.getBoundingClientRect().bottom <= this.viewport().top) {
      this.skip()
    }
  }

  begin() {
    if (this.started || this.events.signal.aborted) return
    if (this.motion.matches || this.seen()) {
      this.finish()
      return
    }

    this.started = true
    this.observer?.disconnect()
    const reveal = () => {
      if (!this.hasArrivalTarget) {
        this.play("lead", this.durationValue)
      } else {
        this.moveTo(this.arrivalTarget, () => this.play("lead", this.durationValue))
      }
    }
    const previewReady = () => { this.timer = setTimeout(reveal, this.previewDelayValue) }
    if (this.autoStartValue) this.moveTo(this.preview, previewReady, { smooth: false })
    else previewReady()
  }

  moveTo(target, callback, { smooth = true, center = false } = {}) {
    // A previous viewport adjustment must not reveal text in a later phase.
    cancelAnimationFrame(this.frame)
    const deadline = performance.now() + 1200
    let moved = false
    let lastScroll = window.scrollY
    let lastHeight
    let stableSince
    const settle = now => {
      const viewport = this.viewport()
      const visual = window.visualViewport
      const contracted = visual && viewport.height < document.documentElement.clientHeight / visual.scale - 24
      if (!moved && (!contracted || now > deadline - 350)) {
        moved = true
        stableSince = now
        if (!this.fits(target, viewport)) {
          const { top, height } = target.getBoundingClientRect()
          const available = viewport.bottom - viewport.top
          const desired = viewport.top + (center ? Math.max(0, (available - height) / 2) : 0)
          this.scrolling = true
          window.scrollTo({ top: window.scrollY + top - desired, behavior: smooth ? "smooth" : "instant" })
        }
      }

      if (Math.abs(window.scrollY - lastScroll) > .5 || Math.abs(viewport.height - lastHeight) > 1 || !stableSince) {
        stableSince = now
      }
      lastScroll = window.scrollY
      lastHeight = viewport.height
      if ((moved && now - stableSince > 110) || now > deadline) {
        this.scrolling = false
        callback()
      } else {
        this.frame = requestAnimationFrame(settle)
      }
    }
    this.frame = requestAnimationFrame(settle)
  }

  play(phase, duration) {
    this.element.dataset.trialNarrationPhase = phase
    this.element.dataset.trialNarrationState = "playing"
    // The fallback allows text to appear when a browser suppresses CSS animation events.
    this.fallbackAt = performance.now() + duration + 240
    this.armFallback()
  }

  armFallback() {
    this.timer = setTimeout(() => {
      if (this.element.dataset.trialNarrationPhase === "lead" && this.hasNextTarget) this.advance()
      else this.complete()
    }, Math.max(0, this.fallbackAt - performance.now()))
  }

  advance() {
    clearTimeout(this.timer)
    this.element.dataset.trialNarrationPhase = "hold"
    this.timer = setTimeout(() => {
      this.moveTo(this.nextTarget, () => this.play("finale", this.nextDurationValue), {
        center: this.nextTarget.hasAttribute("data-trial-narration-center")
      })
    }, this.nextDelayValue)
  }

  handleAnimationEnd = event => {
    if (this.element.dataset.trialNarrationState !== "playing") return

    const phase = this.element.dataset.trialNarrationPhase
    if (event.target === this.cue && phase === "lead" && this.hasNextTarget) this.advance()
    if (event.target === this.lastLine && (!this.hasNextTarget || phase === "finale")) this.complete()
  }

  handleAnimationStart = event => {
    if (!(this.hasArrivalTarget || this.hasNextTarget) || !event.target.matches("[data-trial-line]")) return
    if (this.fits(event.target) || this.following || this.element.dataset.trialNarrationPhase === "hold") return

    // Give longer text on a narrow or enlarged display a chance to enter the
    // visible area before consuming its animation.
    const animations = this.element.getAnimations?.({ subtree: true })?.filter(animation => animation.playState === "running") || []
    if (animations.length === 0) return

    this.following = true
    const started = performance.now()
    clearTimeout(this.timer)
    animations.forEach(animation => animation.pause())
    this.moveTo(event.target, () => {
      this.following = false
      animations.forEach(animation => animation.play())
      this.fallbackAt += performance.now() - started
      this.armFallback()
    })
  }

  handleClick = event => {
    if (!event.target.closest?.("a, button, input, summary, select, textarea, label")) this.skip()
  }

  handleFocus = event => {
    if (!this.onSkipButton(event) && (this.hasArrivalTarget || this.hasNextTarget)) this.skip()
  }

  onSkipButton(event) {
    return this.hasSkipTarget && event.target instanceof Node && this.skipTarget.contains(event.target)
  }

  handleManual = event => {
    if (!this.onSkipButton(event)) this.skip()
  }

  handleKey = event => {
    if (event.key === "Escape" && this.inView(this.element)) this.skip()
    else if ((this.hasArrivalTarget || this.hasNextTarget) && MANUAL_KEYS.includes(event.key)) this.handleManual(event)
  }

  handleMotion = () => {
    if (this.motion.matches) this.skip()
  }

  handleVisibility = () => {
    if (document.hidden) this.finish()
  }

  complete() {
    this.remember()
    this.finish()
  }

  skip = () => {
    this.complete()
  }

  finish = () => {
    clearTimeout(this.timer)
    cancelAnimationFrame(this.frame)
    this.observer?.disconnect()
    this.events?.abort()
    if (this.scrolling) window.scrollTo({ top: window.scrollY, behavior: "instant" })
    delete this.element.dataset.trialNarrationState
    delete this.element.dataset.trialNarrationPhase
    this.started = false
    this.scrolling = false
    this.following = false
    if (this.hasSkipTarget) {
      if (document.activeElement === this.skipTarget && this.element.isConnected) this.element.focus({ preventScroll: true })
      this.skipTarget.hidden = true
    }
  }
}
