import { Controller } from "@hotwired/stimulus"
import { trialViewport } from "controllers/trial_viewport"

export default class extends Controller {
  static targets = ["input", "button", "status", "submit"]
  static values = { key: String, example: String, restore: Boolean, clear: Boolean }

  connect() {
    if (this.clearValue) {
      this.store("")
      return
    }

    if (this.restoreValue) this.restoreDraft()
    this.syncButton()
    this.publishGuideState()
  }

  restoreDraft() {
    if (this.inputTarget.value) {
      this.store(this.inputTarget.value)
      return
    }

    try {
      this.inputTarget.value = sessionStorage.getItem(this.keyValue) || ""
    } catch {
      // The form still works if session storage is disabled.
    }
  }

  fill() {
    if (this.inputTarget.value !== "") return

    this.inputTarget.value = this.exampleValue
    this.syncButton()
    this.store(this.inputTarget.value)
    this.statusTarget.textContent = "✓ 入力例を反映しました"
    this.revealResult()
    this.publishGuideState("example-applied")
  }

  remember(event) {
    this.syncButton()
    this.statusTarget.textContent = ""
    if (event.isComposing) return

    this.store(this.inputTarget.value)
    this.publishGuideState()
  }

  syncButton() {
    this.buttonTarget.setAttribute("aria-disabled", String(this.inputTarget.value !== ""))
  }

  publishGuideState(nonemptyState = "ready") {
    const state = this.inputTarget.value.trim() ? nonemptyState : "empty"
    if (this.element.dataset.trialAnswerState !== state) this.element.dataset.trialAnswerState = state
  }

  revealResult() {
    if (document.activeElement === this.inputTarget) return

    const { top, bottom } = trialViewport(this.inputTarget)
    const roomBeforeInput = this.inputTarget.getBoundingClientRect().top - top
    const amountToSubmit = this.submitTarget.getBoundingClientRect().bottom - bottom
    const scroll = Math.min(roomBeforeInput, amountToSubmit)
    if (scroll > 0) window.scrollBy({ top: Math.ceil(scroll), behavior: "instant" })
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
