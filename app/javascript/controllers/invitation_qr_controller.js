import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["image", "status"]
  static values = { code: String }

  async connect() {
    this.imageTarget.hidden = true
    try {
      const { default: QRCode } = await import("invitation-qr-generator")
      if (!this.element.isConnected) return

      const qr = new QRCode(0, 0) // Automatic version, error correction M.
      qr.addData(window.location.origin + "/account#invite=" + this.codeValue)
      qr.make()
      this.draw(qr)
      this.imageTarget.hidden = false
    } catch {
      if (this.element.isConnected) this.statusTarget.textContent = "QRコードを表示できません。招待用IDをお使いください。"
    }
  }

  draw(qr) {
    const size = qr.getModuleCount()
    const border = 4
    const scale = 6
    const canvas = this.imageTarget
    canvas.width = canvas.height = (size + border * 2) * scale
    const ctx = canvas.getContext("2d")
    ctx.fillStyle = "#fff"
    ctx.fillRect(0, 0, canvas.width, canvas.height)
    ctx.fillStyle = "#103923"
    for (let y = 0; y < size; y++) {
      for (let x = 0; x < size; x++) {
        if (qr.isDark(y, x)) ctx.fillRect((x + border) * scale, (y + border) * scale, scale, scale)
      }
    }
  }
}
