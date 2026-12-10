import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["primary", "option"]

  connect() {
    this.refresh()
  }

  refresh() {
    for (const option of this.optionTargets) {
      option.disabled = option.value === this.primaryTarget.value
      if (option.disabled) option.checked = false
    }
  }
}
