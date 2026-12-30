import { Controller } from "@hotwired/stimulus"

const FRAME_STALL_MS = 2500
const FRAME_POLL_MS = 250
const FRAME_END_TOLERANCE = 0.5

export default class extends Controller {
  static targets = ["dialog", "video", "status", "sound", "playback", "report", "fallback", "retry", "original", "confirmation"]
  static values = { source: String, originalSource: String }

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
    this.usingOriginal = false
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
    this.reload(this.usingOriginal ? this.originalSourceValue : this.sourceValue)
  }

  useOriginal() {
    if (!this.active || this.fallbackTarget.hidden || this.usingOriginal) return
    this.usingOriginal = true
    this.reload(this.originalSourceValue)
  }

  reload(source) {
    const video = this.videoTarget
    this.setMuted(true)
    // Start with a fresh media load rather than seeking on stale metadata.
    video.src = source
    this.play()
    this.playbackTarget.focus({ preventScroll: true })
  }

  play(message = "動画を読み込んでいます…") {
    const video = this.videoTarget
    const attempt = {
      video,
      frameAt: performance.now(),
      clockAtFrame: video.currentTime,
      frameTime: null,
      frameCount: this.displayedFrameCount(video)
    }
    this.attempt = attempt
    this.showFallback(false)
    this.beginWait(message)
    this.watchFrames(attempt)

    // Keep play in the trusted activation, including on iPhone Safari.
    try {
      video.play()?.catch(() => {
        if (this.attempt === attempt) this.showPlayFailure()
      })
    } catch {
      if (this.attempt === attempt) this.showPlayFailure()
    }
  }

  watchFrames(attempt) {
    const { video } = attempt
    const hasFrameCallbacks = typeof video.requestVideoFrameCallback === "function"
    if (hasFrameCallbacks) {
      const presented = (_now, metadata) => {
        if (this.attempt !== attempt) return
        attempt.callback = video.requestVideoFrameCallback(presented)
        this.framePresented(attempt, metadata.mediaTime)
      }
      attempt.callback = video.requestVideoFrameCallback(presented)
    }
    attempt.watchdog = setInterval(() => {
      if (this.attempt !== attempt || document.hidden || video.paused || video.seeking) return
      if (!hasFrameCallbacks) {
        const count = this.displayedFrameCount(video)
        if (count > attempt.frameCount) this.framePresented(attempt, video.currentTime)
        attempt.frameCount = count
      }
      // Buffering can stop both tracks. A moving media clock without new video
      // frames is a separate failure, including while playback is muted.
      if (performance.now() - attempt.frameAt >= FRAME_STALL_MS &&
          video.currentTime - attempt.clockAtFrame >= FRAME_END_TOLERANCE) this.reportFrameFailure()
    }, FRAME_POLL_MS)
  }

  displayedFrameCount(video) {
    const quality = video.getVideoPlaybackQuality?.()
    return quality ? quality.totalVideoFrames - quality.droppedVideoFrames : 0
  }

  framePresented(attempt, mediaTime) {
    const { video } = attempt
    if (document.hidden || video.seeking || !Number.isFinite(mediaTime) ||
        (attempt.frameTime !== null && mediaTime <= attempt.frameTime)) return

    // This confirms a frame was submitted for display, not the final screen pixels.
    attempt.frameAt = performance.now()
    attempt.clockAtFrame = video.currentTime
    attempt.frameTime = mediaTime
    if (!video.paused && this.waitTimer != null) {
      this.clearWait()
      this.playbackTarget.textContent = "一時停止"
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
    if (this.hasStatusTarget) this.statusTarget.textContent = ""
  }

  paused() {
    // A pause event queued before a new play click can arrive after playback resumes.
    if (this.active && this.attempt && this.videoTarget.paused && !this.videoTarget.ended) this.setPaused()
  }

  setPaused() {
    this.stopAttempt()
    this.playbackTarget.textContent = "再開"
  }

  stopAttempt() {
    const attempt = this.attempt
    this.attempt = null
    if (attempt) {
      clearInterval(attempt.watchdog)
      if (attempt.callback != null) attempt.video.cancelVideoFrameCallback?.(attempt.callback)
    }
    this.clearWait()
  }

  showFallback(visible) {
    this.fallbackTarget.hidden = !visible
    this.playbackTarget.hidden = visible
    this.soundTarget.hidden = visible
    this.reportTarget.hidden = visible
    this.originalTarget.hidden = this.usingOriginal
  }

  failed() {
    if (this.active && this.videoTarget.error) this.showPlayFailure()
  }

  showPlayFailure() {
    this.showRetry("動画を再生できませんでした。")
  }

  reportFrameFailure() {
    if (this.active && this.fallbackTarget.hidden) this.showRetry("映像の更新を確認できませんでした。")
  }

  showRetry(message) {
    this.setPaused()
    this.setMuted(true)
    this.videoTarget.pause()
    this.closeSoundCheck()
    this.statusTarget.textContent = message
    const focus = document.activeElement
    this.showFallback(true)
    if (focus === this.playbackTarget || focus === this.soundTarget || focus === this.reportTarget) {
      this.retryTarget.focus({ preventScroll: true })
    }
  }

  ended() {
    const attempt = this.attempt
    const video = this.videoTarget
    if (!this.active || !attempt || document.hidden || !video.ended) return

    if (attempt.frameTime === null || !Number.isFinite(video.duration) ||
        video.duration - attempt.frameTime > FRAME_END_TOLERANCE ||
        performance.now() - attempt.frameAt > FRAME_STALL_MS) {
      this.reportFrameFailure()
      return
    }
    this.finish()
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
    this.stopAttempt()
    this.trigger = null
    this.closeSoundCheck()
    if (this.hasVideoTarget) this.release(this.videoTarget)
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
  }

  plainClick(event) {
    return !event.defaultPrevented && event.button === 0 &&
      !event.metaKey && !event.ctrlKey && !event.shiftKey && !event.altKey
  }
}
