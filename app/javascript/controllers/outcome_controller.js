import { Controller } from "@hotwired/stimulus"

function inline(value) {
  return value.replace(/[\r\n\v\f\u0085\u2028\u2029]+/g, " ").trim()
}

export default class extends Controller {
  static targets = ["source", "count", "editor", "preview", "result"]

  connect() {
    this.count()
    if (this.hasPreviewTarget) this.refresh()
  }

  count() {
    if (!this.hasCountTarget) return

    this.countTarget.textContent = `${this.sourceTargets.filter(input => input.checked).length}件選択中`
    this.countTarget.hidden = false
  }

  // Mirror OutcomeParagraph.compose without changing the source fields or their order.
  refresh() {
    const order = JSON.parse(this.previewTarget.dataset.displayOrder)
    const sources = this.editorTargets
    const passages = order.map(index => sources[index])
    if (this.hasResultTarget) passages.unshift(this.resultTarget)
    const authorsByText = new Map()
    for (const field of passages) {
      const text = inline(field.value)
      if (!text) continue

      if (!authorsByText.has(text)) authorsByText.set(text, new Set())
      authorsByText.get(text).add(inline(field.dataset.speaker))
    }

    const groups = []
    for (const [text, speakers] of authorsByText) {
      const names = [...speakers]
      const previous = groups[groups.length - 1]
      if (previous?.names.length === names.length && names.every((name, i) => name === previous.names[i])) {
        previous.text += /[。？！?!、]$/.test(previous.text) ? text : ` ${text}`
      } else {
        groups.push({ text, names })
      }
    }
    this.previewTarget.textContent = groups.map(({ text, names }) => `${text}（${names.join("・")}）`).join("")
  }
}
