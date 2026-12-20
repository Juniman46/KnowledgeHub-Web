import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "video", "status", "sound", "playback", "fallback", "confirmation"]
  static values = { source: String }

  connect() {
    this.events = new AbortController()
    const { signal } = this.events
    document.addEventListener("turbo:before-visit", this.reset, { signal })
    document.addEventListener("turbo:before-cache", this.reset, { signal })
    document.addEventListener("visibilitychange", this.onVisibilityChange, { signal })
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
    this.setMuted(true)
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

  setMuted(muted) {
    this.videoTarget.muted = muted
    this.soundTarget.textContent = muted ? "音を出す" : "消音"
  }

  toggleSound() {
    if (!this.active || this.confirmationTarget.open || this.soundTarget.hidden) return
    if (!this.videoTarget.muted) return this.setMuted(true)

    // Keep the first tap silent and hold the current frame during the output check.
    this.resumeAfterCheck = Boolean(this.attempt)
    this.setPaused()
    this.videoTarget.pause()
    this.confirmationTarget.showModal()
  }

  cancelSound(event) {
    event.preventDefault()
    this.finishSoundCheck(false)
  }

  confirmSound() {
    this.finishSoundCheck(true)
  }

  finishSoundCheck(allowSound) {
    if (!this.active || !this.confirmationTarget.open || document.hidden) return

    const resume = this.resumeAfterCheck
    this.closeSoundCheck()
    this.setMuted(!allowSound)
    this.soundTarget.focus({ preventScroll: true })
    if (resume) this.play("再開しています…")
  }

  closeSoundCheck() {
    this.resumeAfterCheck = false
    if (this.hasConfirmationTarget && this.confirmationTarget.open) this.confirmationTarget.close()
  }

  onVisibilityChange = () => {
    if (!this.active || !document.hidden) return

    this.setMuted(true)
    this.closeSoundCheck()
    if (this.attempt) this.setPaused()
    this.videoTarget.pause()
  }

  togglePlayback() {
    if (!this.active || this.confirmationTarget.open || this.playbackTarget.hidden) return
    if (this.attempt) {
      this.setPaused()
      this.videoTarget.pause()
    } else {
      this.play("再開しています…")
    }
  }

  retry() {
    if (!this.active || this.fallbackTarget.hidden) return
    const video = this.videoTarget
    const position = video.currentTime
    this.setMuted(true)
    video.load()
    // Some engines only accept seeking once metadata is available. A retry can
    // still start at the beginning if the media is not seekable yet.
    if (position > 0) {
      try { video.currentTime = position } catch { /* Start from the beginning. */ }
    }
    this.play()
    this.playbackTarget.focus({ preventScroll: true })
  }

  play(message = "動画を読み込んでいます…") {
    const attempt = Symbol()
    this.attempt = attempt
    this.showFallback(false)
    this.beginWait(message)

    // Keep play in the trusted activation, including on iPhone Safari.
    try {
      this.videoTarget.play()?.catch(() => {
        if (this.attempt === attempt) this.showPlayFailure()
      })
    } catch {
      if (this.attempt === attempt) this.showPlayFailure()
    }
  }

  waiting() {
    if (this.active && this.attempt && this.videoTarget.readyState < HTMLMediaElement.HAVE_FUTURE_DATA) {
      this.beginWait("動画を読み込んでいます…")
    }
  }

  beginWait(message) {
    if (this.waitTimer != null) return
    this.playbackTarget.textContent = "待機を中止"
    this.statusTarget.textContent = message
    this.waitPosition = this.videoTarget.currentTime
    const attempt = this.attempt
    const timer = setTimeout(() => {
      if (this.attempt === attempt && this.waitTimer === timer) {
        this.showRetry("読み込みに時間がかかっています。")
      }
    }, 8000)
    this.waitTimer = timer
  }

  clearWait() {
    clearTimeout(this.waitTimer)
    this.waitTimer = null
    this.statusTarget.textContent = ""
  }

  loaded() {
    if (this.active && this.videoTarget.readyState >= HTMLMediaElement.HAVE_CURRENT_DATA) {
      this.videoTarget.dataset.ready = "true"
    }
  }

  playing(event) {
    const video = this.videoTarget
    if (!this.active || !this.attempt || video.paused || this.waitTimer == null) return

    if (event.type === "playing") {
      if (video.readyState < HTMLMediaElement.HAVE_FUTURE_DATA) return
    } else if (video.seeking || video.currentTime <= this.waitPosition) {
      return
    }

    this.loaded()
    this.clearWait()
    this.playbackTarget.textContent = "一時停止"
  }

  paused() {
    // A pause event queued before a new play click can arrive after playback resumes.
    if (this.active && this.attempt && this.videoTarget.paused) this.setPaused()
  }

  setPaused() {
    this.attempt = null
    this.clearWait()
    this.playbackTarget.textContent = "再開"
  }

  showFallback(visible) {
    this.fallbackTarget.hidden = !visible
    this.playbackTarget.hidden = visible
    this.soundTarget.hidden = visible
  }

  failed() {
    if (this.active && this.videoTarget.error) this.showPlayFailure()
  }

  showPlayFailure() {
    this.showRetry("動画を再生できませんでした。")
  }

  showRetry(message) {
    this.setPaused()
    this.setMuted(true)
    this.videoTarget.pause()
    this.closeSoundCheck()
    this.statusTarget.textContent = message
    const focus = document.activeElement
    this.showFallback(true)
    if (focus === this.playbackTarget || focus === this.soundTarget) {
      this.fallbackTarget.querySelector("button").focus({ preventScroll: true })
    }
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
    clearTimeout(this.waitTimer)
    this.waitTimer = null
    this.closeSoundCheck()
    if (this.hasVideoTarget) this.release(this.videoTarget)
    if (this.hasStatusTarget) this.statusTarget.textContent = ""
    if (this.hasFallbackTarget) this.fallbackTarget.hidden = true
    if (this.hasDialogTarget && this.dialogTarget.open) this.dialogTarget.close()
  }

  restore = (event) => {
    if (event.persisted) this.navigating = false
  }

  release(video) {
    video.muted = true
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
