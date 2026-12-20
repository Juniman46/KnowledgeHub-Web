import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "video", "status", "sound", "playback", "fallback"]
  static values = { source: String }

  connect() {
    this.events = new AbortController()
    const { signal } = this.events
    document.addEventListener("turbo:before-visit", this.reset, { signal })
    document.addEventListener("turbo:before-cache", this.reset, { signal })
    window.addEventListener("pagehide", this.reset, { signal })
    window.addEventListener("pageshow", this.restore, { signal })
  }

  disconnect() {
    this.events.abort()
    this.reset()
  }

  videoTargetDisconnected(video) {
    this.release(video)
  }

  open(event) {
    if (!this.plainClick(event) || !this.dialogTarget.showModal) return
    if (this.active || this.navigating) {
      event.preventDefault()
      return
    }

    try {
      this.dialogTarget.showModal()
    } catch {
      // Leave the link usable if this browser cannot display a modal dialog.
      return
    }

    event.preventDefault()
    this.trigger = event.currentTarget
    this.active = true
    this.videoTarget.muted = true
    this.soundTarget.textContent = "音を出す"
    this.videoTarget.src = this.sourceValue
    this.play()
  }

  dismiss(event) {
    event.preventDefault()
    const trigger = this.trigger
    this.reset()
    trigger?.focus({ preventScroll: true })
  }

  didClose() {
    if (!this.dialogTarget.open) this.reset()
  }

  toggleSound() {
    const video = this.videoTarget
    video.muted = !video.muted
    this.soundTarget.textContent = video.muted ? "音を出す" : "消音"
  }

  togglePlayback() {
    if (this.attempt) {
      this.setPaused()
      this.videoTarget.pause()
    } else {
      this.retry()
    }
  }

  retry() {
    if (!this.active) return
    if (this.videoTarget.error) this.videoTarget.load()
    this.play()
  }

  play() {
    const attempt = Symbol()
    this.attempt = attempt
    this.fallbackTarget.hidden = true
    this.playbackTarget.textContent = "一時停止"
    this.waiting()

    // Keep play in the trusted activation, including on iPhone Safari.
    try {
      this.videoTarget.play()?.catch(() => {
        if (this.attempt === attempt) this.failed()
      })
    } catch {
      this.failed()
    }
  }

  waiting() {
    if (this.active && this.attempt && this.videoTarget.readyState < HTMLMediaElement.HAVE_FUTURE_DATA) {
      this.statusTarget.textContent = "動画を読み込み中です。スキップして投稿へ進めます。"
    }
  }

  loaded() {
    if (this.active) this.videoTarget.dataset.ready = "true"
  }

  playing() {
    if (!this.active || !this.attempt) return
    this.loaded()
    this.statusTarget.textContent = ""
  }

  paused() {
    // A pause event queued before a new play click can arrive after playback resumes.
    if (this.active && this.attempt && this.videoTarget.paused) this.setPaused()
  }

  setPaused() {
    this.attempt = null
    this.statusTarget.textContent = ""
    this.playbackTarget.textContent = "再開"
  }

  failed() {
    if (!this.active) return
    this.setPaused()
    this.statusTarget.textContent = "動画を再生できませんでした。もう一度再生するか、投稿へ進めます。"
    this.fallbackTarget.hidden = false
  }

  ended() {
    if (this.videoTarget.ended) this.finish()
  }

  finish(event) {
    if (event && !this.plainClick(event)) return
    event?.preventDefault()
    if (!this.active || this.navigating) return

    const path = this.trigger.href
    this.navigating = true
    this.reset()
    if (window.Turbo) window.Turbo.visit(path)
    else window.location.assign(path)
  }

  reset = () => {
    this.active = false
    this.attempt = null
    this.trigger = null
    if (this.hasVideoTarget) this.release(this.videoTarget)
    if (this.hasStatusTarget) this.statusTarget.textContent = ""
    if (this.hasFallbackTarget) this.fallbackTarget.hidden = true
    if (this.hasDialogTarget && this.dialogTarget.open) this.dialogTarget.close()
  }

  restore = (event) => {
    if (event.persisted) this.navigating = false
  }

  release(video) {
    if (!video.hasAttribute("src")) return

    video.pause()
    video.removeAttribute("src")
    video.load()
    delete video.dataset.ready
  }

  plainClick(event) {
    return !event.defaultPrevented && event.button === 0 &&
      !event.metaKey && !event.ctrlKey && !event.shiftKey && !event.altKey
  }
}
