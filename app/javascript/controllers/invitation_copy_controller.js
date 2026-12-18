import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["url", "button", "status"]

  connect() {
    this.buttonTarget.hidden = false
  }

  async copy() {
    const field = this.urlTarget
    try {
      await navigator.clipboard.writeText(field.value)
      this.statusTarget.textContent = "リンクをコピーしました。"
    } catch {
      field.focus()
      field.select()
      field.setSelectionRange(0, field.value.length)
      this.statusTarget.textContent = "自動でコピーできませんでした。選択したリンクを手動でコピーしてください。"
    }
  }
}
