import { Controller } from "@hotwired/stimulus"

const inset = 16

export default class extends Controller {
  connect() {
    this.events = new AbortController()
    const { signal } = this.events
    document.addEventListener("turbo:load", this.land, { signal })
    document.addEventListener("turbo:before-cache", this.clear, { signal })
    window.addEventListener("pagehide", this.clear, { signal })
    this.land()
  }

  disconnect() {
    this.events.abort()
    cancelAnimationFrame(this.frame)
  }

  clear = () => {
    cancelAnimationFrame(this.frame)
    this.element.querySelectorAll("[data-record-comment-notice]").forEach((notice) => notice.remove())
    this.element.querySelectorAll("[data-comment-arrived]").forEach((comment) => comment.removeAttribute("data-comment-arrived"))
  }

  land = () => {
    const anchor = document.getElementById(location.hash.slice(1))
    // Turbo's fetch follows the redirect without the fragment in its response URL.
    const notice = this.element.querySelector("[data-record-comment-notice]")
    const comment = anchor?.classList.contains("record-comment-anchor") ? anchor : notice?.closest(".record-comment-anchor")
    if (!comment || comment.hasAttribute("data-comment-arrived")) return

    cancelAnimationFrame(this.frame)
    this.frame = requestAnimationFrame(() => {
      if (!comment.isConnected) return

      if (location.hash === `#${comment.id}`) {
        const url = new URL(location.href)
        url.hash = ""
        history.replaceState(history.state, "", url)
      }
      this.keepReadable(comment, comment)
      comment.focus({ preventScroll: true })
      comment.setAttribute("data-comment-arrived", "")
    })
  }

  reveal(event) {
    const summary = event.currentTarget
    const details = summary.parentElement
    if (event.defaultPrevented) return

    const closing = details.open
    const previousTop = summary.getBoundingClientRect().top
    cancelAnimationFrame(this.frame)
    this.frame = requestAnimationFrame(() => {
      if (!details.isConnected || details.open === closing) return

      if (closing) {
        const displacement = summary.getBoundingClientRect().top - previousTop
        if (Math.abs(displacement) > 1) window.scrollBy({ top: displacement, behavior: "instant" })
        return
      }
      const first = details.querySelector(".record-comment-anchor .record-addendum-body")
      if (first) this.keepReadable(summary, first)
    })
  }

  keepReadable(start, end) {
    const { offsetTop = 0, height = window.innerHeight } = window.visualViewport || {}
    const top = offsetTop + inset
    const bottom = offsetTop + height - inset
    const startY = start.getBoundingClientRect().top
    const endY = end.getBoundingClientRect().bottom
    const clippedEnd = Math.min(endY, startY + bottom - top)
    const amount = startY < top ? startY - top : Math.max(clippedEnd - bottom, 0)
    if (Math.abs(amount) > 1) window.scrollBy({ top: amount, behavior: "instant" })
  }
}
