import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "button"]
  static values = { key: String, example: String, restore: Boolean, clear: Boolean }

  connect() {
    if (this.clearValue) {
      this.store("")
      return
    }

    if (this.restoreValue && this.inputTarget.value === "") {
      try {
        this.inputTarget.value = sessionStorage.getItem(this.keyValue) || ""
      } catch {
        // The form still works if session storage is disabled.
      }
    }
    this.buttonTarget.disabled = this.inputTarget.value !== ""
  }

  fill() {
    if (this.inputTarget.value !== "") return

    this.inputTarget.value = this.exampleValue
    this.inputTarget.focus({ preventScroll: true })
    this.inputTarget.dispatchEvent(new Event("input", { bubbles: true }))
  }

  remember() {
    this.buttonTarget.disabled = this.inputTarget.value !== ""
    this.store(this.inputTarget.value)
  }

  store(value) {
    try {
      if (value) sessionStorage.setItem(this.keyValue, value)
      else sessionStorage.removeItem(this.keyValue)
    } catch {
      // The form still works if session storage is disabled.
    }
  }
}
