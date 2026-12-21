import { Controller } from "@hotwired/stimulus"
import { positionTrialViewport, trialViewport } from "controllers/trial_viewport"

const stages = [
  "ring-search", "plant-party", "trial-video", "nao-search", "practice-save",
  "practice-example", "ring-replies", "ring-polish", "ring-answer"
]
const delay = 900
const nearbyDistance = 96
const controlSelector = "[data-trial-guide-control]"
const stepSelector = "[data-trial-guide-step]"
const editorSelector = "textarea, input:not([type=submit]):not([type=button]), [contenteditable=true]"
const memory = new Map()

export default class extends Controller {
  connect() {
    const { trialGuideUserId, trialGuideTeamId } = this.element.dataset
    if (!trialGuideUserId || !trialGuideTeamId) return

    this.storageKey = `narehub-trial-guide/${trialGuideUserId}/${trialGuideTeamId}`
    this.storage = this.guideStorage()
    if (!this.storage) return

    this.toggle = this.element.querySelector("[data-trial-guide-toggle]")
    if (!this.toggle) return

    this.events = new AbortController()
    this.motion = matchMedia("(prefers-reduced-motion: reduce)")
    this.manual = new Set()
    const { signal } = this.events
    this.toggle.addEventListener("click", this.toggleGuide, { signal })
    this.updateToggle()
    this.toggle.hidden = false

    for (const event of ["focusin", "focusout", "toggle"]) {
      this.element.addEventListener(event, this.schedule, { capture: true, signal })
    }
    this.element.addEventListener("compositionstart", this.startComposition, { signal })
    this.element.addEventListener("compositionend", this.endComposition, { signal })
    this.element.addEventListener("click", this.activate, { capture: true, signal })
    for (const event of ["pointerdown", "touchstart", "touchmove", "wheel", "keydown"]) {
      window.addEventListener(event, this.interact, { passive: true, signal })
    }
    for (const observed of [window, window.visualViewport].filter(Boolean)) {
      observed.addEventListener("resize", this.schedule, { signal })
      observed.addEventListener("scroll", this.schedule, { passive: true, signal })
    }
    for (const event of ["turbo:before-cache", "turbo:before-render"]) {
      document.addEventListener(event, this.suspend, { signal })
    }
    document.addEventListener("turbo:load", this.resume, { signal })
    window.addEventListener("pagehide", this.suspend, { signal })
    window.addEventListener("pageshow", this.resume, { signal })
    document.addEventListener("visibilitychange", this.visibilityChanged, { signal })
    this.motion.addEventListener?.("change", this.motionChanged, { signal })

    this.observer = new MutationObserver(this.schedule)
    this.observer.observe(this.element, {
      subtree: true, childList: true, attributes: true,
      attributeFilter: [
        "open", "hidden", "disabled", "aria-disabled", "data-trial-answer-state",
        "data-trial-narration-state", "data-trial-ring-positioning"
      ]
    })
    if (window.ResizeObserver) {
      this.resizeObserver = new ResizeObserver(this.schedule)
      this.resizeObserver.observe(this.element)
    }
    this.schedule()
  }

  disconnect() {
    this.suspend()
    this.events?.abort()
    this.observer?.disconnect()
    this.resizeObserver?.disconnect()
    if (this.toggle) this.toggle.hidden = true
  }

  guideStorage() {
    const probe = `${this.storageKey}/probe`
    for (const name of ["localStorage", "sessionStorage"]) {
      try {
        const storage = window[name]
        storage.setItem(probe, "1")
        storage.removeItem(probe)
        return storage
      } catch {
        // Try the next store. Without persistence, leave tutorial actions available without hints.
      }
    }
    return null
  }

  read(name) {
    const key = `${this.storageKey}/${name}`
    try {
      return memory.get(key) ?? this.storage.getItem(key)
    } catch {
      return memory.get(key)
    }
  }

  write(name, value) {
    const key = `${this.storageKey}/${name}`
    memory.set(key, value)
    try {
      this.storage.setItem(key, value)
    } catch {
      // Storage restrictions do not block the tutorial or its controls.
    }
  }

  updateToggle() {
    this.enabled = this.read("preference") !== "off"
    this.toggle.setAttribute("aria-pressed", String(this.enabled))
  }

  toggleGuide = () => {
    this.write("preference", this.enabled ? "off" : "on")
    this.updateToggle()
    this.cancelMove()
    this.hide()
    this.resetDelay()
    this.schedule()
  }

  startComposition = () => {
    this.composing = true
    this.cancelMove()
    this.hide()
    this.resetDelay()
  }

  endComposition = () => {
    this.composing = false
    this.schedule()
  }

  interact = () => {
    const step = this.currentStep()
    if (step) this.manual.add(step.name)
    this.cancelMove()
    this.schedule()
  }

  activate = (event) => {
    const control = event.target?.closest?.(controlSelector)
    if (!control || control.matches(":disabled, [aria-disabled=true]")) return

    this.write(control.closest(stepSelector).dataset.trialGuideStep, "seen")
    this.hide()
    this.resetDelay()
    this.schedule()
  }

  currentStep() {
    for (const name of stages) {
      for (const wrapper of this.element.querySelectorAll(`[data-trial-guide-step="${name}"]`)) {
        const control = wrapper.matches(controlSelector) ? wrapper : wrapper.querySelector(controlSelector)
        const bubble = wrapper.querySelector("[data-trial-guide-bubble]")
        if (bubble && this.applicable(control, name)) return { wrapper, control, bubble, name }
      }
    }
    return null
  }

  applicable(control, name) {
    if (!control || !control.getClientRects().length || control.closest("[hidden]") ||
        control.matches(":disabled, [aria-disabled=true]")) return false

    const closed = control.closest("details:not([open])")
    if (closed && (!control.matches("summary") || control.parentElement !== closed ||
        closed.parentElement.closest("details:not([open])"))) return false
    if (control.matches("details[open] > summary")) return false

    const answerState = control.closest("form")?.dataset.trialAnswerState
    if (name === "practice-example") return answerState === "empty"
    if (name === "practice-save") return answerState === "ready" || answerState === "example-applied"
    return true
  }

  busy(step) {
    if (this.composing || document.hidden || document.documentElement.hasAttribute("data-turbo-preview") ||
        this.element.querySelector("dialog[open]")) return true
    if (step.control.closest("[data-trial-narration-state], [data-trial-ring-positioning]")) return true
    if (step.name === "ring-answer" && this.element.querySelector(".guided-trial-discovery[data-trial-narration-state=playing]")) return true

    // Voice-over and disabled controls should never announce a stage that's still masked by a reveal.
    for (let node = step.control; node && node !== this.element; node = node.parentElement) {
      const style = getComputedStyle(node)
      if (style.visibility === "hidden" || Number(style.opacity) < 0.99) return true
    }
    return false
  }

  schedule = () => {
    if (this.suspended || this.frame) return

    this.frame = requestAnimationFrame(() => {
      this.frame = null
      this.refresh()
    })
  }

  refresh() {
    const step = this.enabled ? this.currentStep() : null
    if (step?.wrapper !== this.step?.wrapper) {
      this.hide()
      this.cancelMove()
      this.resetDelay()
      this.step = step
    }
    if (!step || this.busy(step)) {
      this.hide()
      this.cancelMove()
      this.resetDelay()
      return
    }

    const bottomMargin = Number.parseFloat(getComputedStyle(step.bubble).scrollMarginBlockEnd) || 12
    const viewport = trialViewport(step.bubble, bottomMargin)
    const bubble = step.bubble.getBoundingClientRect()
    const control = step.control.getBoundingClientRect()
    const visible = this.visible(bubble, control, viewport)
    if (this.shown) {
      if (!visible) this.hide()
      return
    }
    if (this.read(step.name)) return
    if (this.moving) return

    const canMove = this.canMove(step, bubble, control, viewport)
    if (!visible && !canMove) {
      this.resetDelay()
      return
    }
    if (!this.settled([bubble.left, bubble.top, bubble.height, control.top, control.bottom, viewport.top, viewport.bottom])) return

    if (visible) this.show(step)
    else this.move(step, bottomMargin)
  }

  visible(bubble, control, viewport) {
    const view = window.visualViewport
    const left = view?.offsetLeft ?? 0
    const right = left + (view?.width ?? window.innerWidth)
    return bubble.width > 0 && bubble.height > 0 && control.height > 0 &&
      Math.min(bubble.top, control.top) >= viewport.top - 1 &&
      Math.max(bubble.bottom, control.bottom) <= viewport.bottom + 1 &&
      Math.min(bubble.left, control.left) >= left - 1 && Math.max(bubble.right, control.right) <= right + 1
  }

  canMove(step, bubble, control, viewport) {
    // Applying the example already positions the editor and its submit button.
    if (step.name === "practice-save" && step.control.form?.dataset.trialAnswerState === "example-applied") return false

    // Guide a nearby action into view; never jump past a paragraph that still needs reading.
    return !this.motion.matches && !viewport.contracted && !document.activeElement?.matches(editorSelector) &&
      !this.manual.has(step.name) && bubble.height > 0 && control.height > 0 &&
      bubble.top <= control.top && control.bottom - bubble.top <= viewport.bottom - viewport.top &&
      bubble.top >= viewport.top - nearbyDistance && control.bottom <= viewport.bottom + nearbyDistance
  }

  settled(geometry) {
    const now = performance.now()
    if (!this.geometry || geometry.some((value, index) => Math.abs(value - this.geometry[index]) > 1)) {
      this.geometry = geometry
      this.stableAt = now + delay
    }
    clearTimeout(this.timer)
    if (now >= this.stableAt) return true

    this.timer = setTimeout(this.schedule, this.stableAt - now)
    return false
  }

  resetDelay() {
    clearTimeout(this.timer)
    this.geometry = null
  }

  move(step, bottomMargin) {
    const motion = new AbortController()
    this.moving = motion
    this.manual.add(step.name)
    positionTrialViewport(step.bubble, {
      last: step.control, nearest: true, bottomMargin, signal: motion.signal
    }, () => {
      this.moving = null
      this.resetDelay()
      this.schedule()
    })
  }

  cancelMove() {
    this.moving?.abort()
    this.moving = null
  }

  show(step) {
    const ids = new Set(step.control.getAttribute("aria-describedby")?.split(/\s+/).filter(Boolean))
    ids.add(step.bubble.id)
    step.control.setAttribute("aria-describedby", Array.from(ids).join(" "))
    if (!step.bubble.hasAttribute("data-trial-guide-description-only")) step.bubble.setAttribute("aria-hidden", "false")
    step.wrapper.setAttribute("data-trial-guide-visible", "")
    this.shown = step
    this.write(step.name, "seen")
  }

  hide() {
    if (!this.shown) return

    const { wrapper, control, bubble } = this.shown
    wrapper.removeAttribute("data-trial-guide-visible")
    bubble.setAttribute("aria-hidden", "true")
    const ids = (control.getAttribute("aria-describedby") || "").split(/\s+/).filter(id => id && id !== bubble.id)
    if (ids.length) control.setAttribute("aria-describedby", ids.join(" "))
    else control.removeAttribute("aria-describedby")
    this.shown = null
  }

  suspend = () => {
    this.suspended = true
    this.composing = false
    cancelAnimationFrame(this.frame)
    this.frame = null
    this.resetDelay()
    this.cancelMove()
    this.hide()
  }

  resume = () => {
    this.suspended = false
    this.updateToggle()
    this.schedule()
  }

  visibilityChanged = () => {
    if (document.hidden) this.suspend()
    else this.resume()
  }

  motionChanged = () => {
    this.cancelMove()
    this.resetDelay()
    this.schedule()
  }
}
