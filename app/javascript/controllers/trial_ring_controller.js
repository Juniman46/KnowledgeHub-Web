import { Controller } from "@hotwired/stimulus"
import { positionTrialViewport, trialViewport } from "controllers/trial_viewport"

const RESULT_BEAT = 260
const MARK_FALLBACK = 600

export default class extends Controller {
  static targets = ["preview", "conversation", "sources", "arrangement", "result", "resultBody"]
  static values = { key: String, terminologyUrl: String }

  connect() {
    this.previewOpen = this.previewTarget.open
    this.arrangementOpen = this.arrangementTarget.open
    this.motion = matchMedia("(prefers-reduced-motion: reduce)")
    this.motion.addEventListener?.("change", this.stop)
    document.addEventListener("turbo:before-cache", this.stop)
    document.addEventListener("turbo:before-render", this.stop)
    window.addEventListener("pagehide", this.stop)
  }

  disconnect() {
    this.stop()
    this.motion.removeEventListener?.("change", this.stop)
    document.removeEventListener("turbo:before-cache", this.stop)
    document.removeEventListener("turbo:before-render", this.stop)
    window.removeEventListener("pagehide", this.stop)
  }

  previewChanged(event) {
    if (event.target !== this.previewTarget || this.previewTarget.open === this.previewOpen) return

    this.previewOpen = this.previewTarget.open
    if (this.previewOpen) {
      this.dispatch("opened")
      if (this.remember("conversation")) {
        const signal = this.listenForPositionInterruption()
        this.positionConversation(signal)
      }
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
    if (!this.remember()) return
    const signal = this.listenForPositionInterruption()
    if (this.motion.matches) {
      this.positionResult(signal, this.stop)
      return
    }

    this.element.classList.add("is-revealing")
    const sources = Array.from(this.sourcesTarget.children).filter(source => source.querySelector("mark"))
    this.revealSource(sources, 0, signal)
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

  revealSource(sources, index, signal) {
    if (signal.aborted) return
    const source = sources[index]
    if (!source) {
      this.timer = setTimeout(() => this.positionResult(signal, this.stop), RESULT_BEAT)
      return
    }

    const mark = source.querySelector("mark")
    const viewport = trialViewport(source)
    const target = source.getBoundingClientRect().height > viewport.bottom - viewport.top ? mark : source
    positionTrialViewport(target, { signal }, visible => {
      if (!visible) {
        this.stop()
        return
      }
      source.dataset.trialRingMark = "revealing"
      const done = () => {
        mark.removeEventListener("animationend", done)
        clearTimeout(this.timer)
        if (signal.aborted) return
        source.dataset.trialRingMark = "shown"
        this.revealSource(sources, index + 1, signal)
      }
      mark.addEventListener("animationend", done, { once: true, signal })
      this.timer = setTimeout(done, MARK_FALLBACK)
    })
  }

  listenForPositionInterruption() {
    this.interaction?.abort()
    this.interaction = new AbortController()
    this.element.setAttribute("data-trial-ring-positioning", "")
    const { signal } = this.interaction
    for (const eventName of ["wheel", "touchstart", "touchmove", "pointerdown", "keydown"]) {
      window.addEventListener(eventName, this.interrupt, { passive: true, signal })
    }
    document.addEventListener("visibilitychange", () => {
      if (document.hidden) this.stop()
    }, { signal })
    return signal
  }

  showConversation(event) {
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return

    event.preventDefault()
    this.stop()
    this.conversationTarget.focus({ preventScroll: true })
    this.positionConversation(this.listenForPositionInterruption(), true)
  }

  skipText(event) {
    if (event.target.closest("a, button, summary, input, textarea, select")) return

    this.skip()
  }

  skip(event) {
    if (!this.element.classList.contains("is-revealing")) return

    event?.preventDefault()
    this.stop()
    if (event?.type === "click") this.resultTarget.focus({ preventScroll: true })
  }

  interrupt = event => {
    if (event.target?.closest?.(".guided-trial-ring-skip, [data-trial-guide-toggle]")) return
    this.stop()
  }

  stop = () => {
    clearTimeout(this.timer)
    this.interaction?.abort()
    this.element.removeAttribute("data-trial-ring-positioning")
    this.element.classList.remove("is-revealing")
    this.element.querySelectorAll("[data-trial-ring-mark]").forEach(source => {
      delete source.dataset.trialRingMark
    })
  }

  positionConversation(signal, align = false) {
    const last = this.sourcesTarget.firstElementChild || this.conversationTarget
    positionTrialViewport(this.conversationTarget, { last, signal, align, smooth: false }, this.stop)
  }

  positionResult(signal, done) {
    positionTrialViewport(this.resultTarget, {
      last: this.resultBodyTarget, signal, smooth: !this.motion.matches
    }, done)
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
