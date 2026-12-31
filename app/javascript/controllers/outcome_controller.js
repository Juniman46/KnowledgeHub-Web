import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["source", "count"]

  connect() {
    this.count()
  }

  preventCheckboxSubmit(event) {
    // Enter on a checkbox can activate even a hidden proposal button.
    if (event.key === "Enter" && event.target.matches('input[type="checkbox"]')) {
      event.preventDefault()
    }
  }

  count() {
    if (!this.hasCountTarget) return

    this.countTarget.textContent = `${this.sourceTargets.filter(input => input.checked).length}件選択中`
    this.countTarget.hidden = false
  }
}
