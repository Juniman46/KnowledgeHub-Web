import { Controller } from "@hotwired/stimulus"

const pollInterval = 10000
const retryInterval = 30000

export default class extends Controller {
  static targets = ["notice", "review"]
  static values = { url: String, lastReply: Number }

  connect() {
    this.finished = false
    this.visibilityChanged()
  }

  disconnect() {
    this.finished = true
    this.pause()
  }

  visibilityChanged() {
    this.pause()
    if (!document.hidden && !this.finished) this.poll()
  }

  pause() {
    clearTimeout(this.timer)
    this.request?.abort()
  }

  async poll() {
    const request = new AbortController()
    this.request = request
    let delay = pollInterval

    try {
      const response = await fetch(this.urlValue, {
        signal: request.signal, cache: "no-store", headers: { Accept: "application/json" }
      })
      if (response.redirected || [401, 403, 404].includes(response.status)) {
        this.finished = true
        return
      }
      if (!response.ok) {
        delay = retryInterval
        return
      }

      const update = await response.json()
      if (request.signal.aborted) return
      if (update.completed) {
        this.showNotice("相談が完結しました。")
        this.finished = true
      } else if (update.latest_reply_id > this.lastReplyValue) {
        this.lastReplyValue = update.latest_reply_id
        this.showNotice("新しい返信が届きました。")
      }
    } catch {
      delay = retryInterval
    } finally {
      if (!request.signal.aborted && !document.hidden && !this.finished) {
        this.timer = setTimeout(() => this.poll(), delay)
      }
    }
  }

  showNotice(message) {
    this.noticeTarget.textContent = message
    this.reviewTarget.hidden = false
  }
}
