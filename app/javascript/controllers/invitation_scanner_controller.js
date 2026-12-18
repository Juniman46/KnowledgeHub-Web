import { Controller } from "@hotwired/stimulus"

// Accept only our own invitation format. Never navigate to a scanned URL or log its contents.
function invitationCode(value) {
  const prefix = window.location.origin + "/account#invite="
  if (!value?.startsWith(prefix)) return
  const code = value.slice(prefix.length)
  if (/^KHQ-[a-f0-9]{32}$/.test(code)) return code
}

async function decoder() {
  if (window.BarcodeDetector) {
    try {
      if ((await BarcodeDetector.getSupportedFormats()).includes("qr_code")) {
        const detector = new BarcodeDetector({ formats: ["qr_code"] })
        return async video => (await detector.detect(video))[0]?.rawValue
      }
    } catch {
      // Some browsers expose BarcodeDetector without a usable QR implementation.
    }
  }

  await import("jsqr")
  const canvas = document.createElement("canvas")
  const context = canvas.getContext("2d", { willReadFrequently: true })
  return video => {
    const scale = Math.min(1, 720 / Math.max(video.videoWidth, video.videoHeight))
    const width = canvas.width = Math.round(video.videoWidth * scale)
    const height = canvas.height = Math.round(video.videoHeight * scale)
    if (!width || !height) return
    context.drawImage(video, 0, 0, width, height)
    const pixels = context.getImageData(0, 0, width, height)
    return window.jsQR(pixels.data, width, height, { inversionAttempts: "dontInvert" })?.data
  }
}

export default class extends Controller {
  static targets = ["dialog", "video", "status", "form", "code", "controls"]

  connect() {
    if (this.hasControlsTarget) this.controlsTarget.hidden = false
  }

  async open() {
    if (this.dialogTarget.open) return

    const session = this.session = new AbortController()
    const { signal } = session
    const end = () => this.close()
    this.dialogTarget.showModal()
    this.dialogTarget.addEventListener("close", end, { signal })
    document.addEventListener("turbo:before-cache", end, { signal })
    document.addEventListener("visibilitychange", () => { if (document.hidden) end() }, { signal })
    window.addEventListener("pagehide", end, { signal })
    this.statusTarget.textContent = "カメラを起動しています。"

    try {
      const stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: "environment" }, audio: false })
      // A permission prompt may outlive the dialog or the page.
      if (signal.aborted) return stream.getTracks().forEach(track => track.stop())
      const video = this.videoTarget
      const timeout = setTimeout(() => {
        this.statusTarget.textContent = "読み取りを終了しました。閉じてからもう一度お試しください。"
        session.abort()
      }, 60000)
      signal.addEventListener("abort", () => {
        clearTimeout(timeout)
        stream.getTracks().forEach(track => track.stop())
        video.srcObject = null
      })
      video.srcObject = stream
      await video.play()
      if (!signal.aborted) await this.scan(video, signal)
    } catch {
      if (signal.aborted) return

      session.abort()
      this.statusTarget.textContent = "カメラを利用できません。画面を閉じて、相手の招待用IDを入力してください。"
    }
  }

  async scan(video, signal) {
    const read = await decoder()
    while (!signal.aborted) {
      const value = await read(video)
      if (signal.aborted) return
      const code = invitationCode(value)
      if (code) {
        this.close()
        this.codeTarget.value = code
        this.formTarget.requestSubmit() // Server-side preview only. Sending requires a separate confirmation.
        return
      }
      this.statusTarget.textContent = value ? "ナレハブの招待用QRコードを読み取ってください。" : "相手のQRコードを画面に映してください。"
      await new Promise(resolve => setTimeout(resolve, 160))
    }
  }

  close() {
    this.session?.abort()
    if (this.hasDialogTarget && this.dialogTarget.open) this.dialogTarget.close()
  }

  disconnect() {
    if (this.hasControlsTarget) this.controlsTarget.hidden = true
    this.close()
  }
}
