import { Controller } from "@hotwired/stimulus"
import { takeInvitationFragment } from "controllers/invitation_fragment"

export default class extends Controller {
  static targets = ["code", "paste", "status"]

  connect() {
    this.pasteTarget.hidden = !navigator.clipboard?.readText
    const qr = takeInvitationFragment()
    if (qr) {
      this.codeTarget.value = qr
      this.statusTarget.textContent = "QRコードを読み取りました。招待相手を確認してください。"
      this.codeTarget.scrollIntoView({ block: "center" })
    }
  }

  async paste() {
    this.codeTarget.value = ""
    try {
      this.fill(await navigator.clipboard.readText())
    } catch {
      this.statusTarget.textContent = "入力欄に直接、招待用IDを貼り付けてください。"
    }
  }

  extract(event) {
    if (!event.clipboardData) return
    event.preventDefault()
    this.fill(event.clipboardData.getData("text/plain"))
  }

  // Never submit a clipboard or chat message. Accept one unambiguous ID only.
  fill(text) {
    const ids = text.normalize("NFKC").toUpperCase().match(/\bKH(?:[ -]?[A-HJ-NP-Z2-9]{4}){3}\b/g)
    if (ids?.length !== 1) {
      this.codeTarget.value = ""
      this.statusTarget.textContent = "招待用IDを1つだけ貼り付けてください。"
      return
    }
    this.codeTarget.value = ids[0].replaceAll(" ", "-")
    this.statusTarget.textContent = "招待用IDを貼り付けました。"
  }
}
