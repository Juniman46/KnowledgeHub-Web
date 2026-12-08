import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "button"]
  static values = { label: String }

  connect() {
    this.hide()
    this.buttonTarget.hidden = false
  }

  toggle() {
    this.setVisible(this.inputTarget.type === "password")
  }

  hide() {
    this.setVisible(false)
  }

  setVisible(visible) {
    const action = visible ? "隠す" : "表示"
    this.inputTarget.type = visible ? "text" : "password"
    this.buttonTarget.textContent = action
    this.buttonTarget.setAttribute("aria-label", `${this.labelValue}を${action}`)
  }
}
