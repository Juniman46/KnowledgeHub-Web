import { Controller } from "@hotwired/stimulus"

const pollDelay = 15000
const retryDelay = 45000

export default class extends Controller {
  static values = { url: String, state: String }

  connect() {
    document.addEventListener("visibilitychange", this.onVisibility)
    if (!document.hidden) this.timer = setTimeout(this.poll, pollDelay)
  }

  disconnect() {
    document.removeEventListener("visibilitychange", this.onVisibility)
    this.pause()
  }

  pause() {
    clearTimeout(this.timer)
    this.request?.abort()
  }

  onVisibility = () => {
    this.pause()
    if (!document.hidden) this.poll()
  }

  // Do not discard a representative's half-entered ID or interrupt camera access.
  get busy() {
    return this.element.querySelector('dialog[open], input:focus, [aria-busy="true"]') ||
      this.element.querySelector('input[name="invite_code"]')?.value ||
      (this.element.querySelector('[data-invitation-recipient-target="team"]') &&
        this.element.querySelector('[data-invitation-recipient-target="scanHint"]:not([hidden])'))
  }

  poll = async () => {
    if (document.hidden || !this.element.isConnected) return
    const request = this.request = new AbortController()
    let delay = pollDelay
    try {
      if (this.busy) return

      const response = await fetch(this.urlValue, {
        cache: "no-store", headers: { Accept: "application/json" }, signal: request.signal
      })
      if (response.redirected || [401, 403, 404].includes(response.status)) {
        this.pause()
        return
      }
      if (!response.ok) {
        delay = retryDelay
        return
      }
      const { state } = await response.json()
      if (!request.signal.aborted && !this.busy && typeof state === "string" && state !== this.stateValue) {
        this.pause()
        window.location.reload()
      }
    } catch {
      delay = retryDelay
    } finally {
      if (!request.signal.aborted && !document.hidden) this.timer = setTimeout(this.poll, delay)
    }
  }
}
