import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  rememberFocus(event) {
    this.hadFocus = document.activeElement === event.submitter
  }

  restoreFocus() {
    if (!this.hadFocus) return

    this.hadFocus = false
    this.frame = requestAnimationFrame(() => {
      if (document.activeElement === document.body) {
        this.element.querySelector("button:not(:disabled)")?.focus({ preventScroll: true })
      }
    })
  }

  disconnect() {
    cancelAnimationFrame(this.frame)
  }
}
