import { Controller } from "@hotwired/stimulus"

// Turbo may try to scroll to the old card anchor while its history is closed.
export default class extends Controller {
  connect() {
    const row = document.getElementById(location.hash.slice(1))
    if (!row || !this.element.contains(row)) return

    const history = row.closest(".consultation-thread details")
    if (!history || history.open) return

    history.open = true
    row.focus({ preventScroll: true })
    row.scrollIntoView({ block: "start" })
  }
}
