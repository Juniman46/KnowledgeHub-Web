import { Controller } from "@hotwired/stimulus"

// Without JavaScript both the original and the editable proposal remain visible.
export default class extends Controller {
  static targets = ["source", "count", "switch", "editor"]

  connect() {
    this.count()
    if (!this.hasSwitchTarget) return

    this.switchTarget.hidden = false
    this.element.dataset.reading = "draft"
    this.editorTargets.forEach(editor => {
      // Never obscure an empty field or an edit restored by the browser.
      if (editor.value.trim() && editor.value === editor.defaultValue) {
        editor.closest(".completion-card").classList.add("is-preview")
      }
    })
  }

  count() {
    if (!this.hasCountTarget) return

    this.countTarget.textContent = `${this.sourceTargets.filter(input => input.checked).length}件選択中`
    this.countTarget.hidden = false
  }

  compare({ currentTarget }) {
    this.element.dataset.reading = currentTarget.dataset.view
    for (const button of this.switchTarget.querySelectorAll("button")) {
      button.setAttribute("aria-pressed", String(button === currentTarget))
    }
  }

  edit({ currentTarget }) {
    const editor = document.getElementById(currentTarget.getAttribute("aria-controls"))
    editor.closest(".completion-card").classList.remove("is-preview")
    editor.focus()
  }
}
