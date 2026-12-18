import { Controller } from "@hotwired/stimulus"
import { takeInvitationFragment } from "controllers/invitation_fragment"

export default class extends Controller {
  static targets = ["code", "copyButton", "line", "status", "team", "scanHint"]
  static values = { name: String, expires: Number, signedOut: Boolean }

  connect() {
    if (this.hasCopyButtonTarget) this.copyButtonTarget.hidden = false
    if (this.hasLineTarget) {
      // The LINE text-sharing URL scheme supports smartphones only.
      this.lineTarget.disabled = !/iPhone|Android.+Mobile/i.test(navigator.userAgent)
      this.lineTarget.hidden = false
    }
    this.receiveScan()
    window.addEventListener("hashchange", this.receiveScan)
  }

  disconnect() {
    window.removeEventListener("hashchange", this.receiveScan)
    this.scan?.abort()
  }

  async copy() {
    try {
      await navigator.clipboard.writeText(this.codeTarget.textContent.trim())
      this.statusTarget.textContent = "招待用IDをコピーしました。代表者にだけ送ってください。"
    } catch {
      this.statusTarget.textContent = "上の招待用IDを選択してコピーしてください。"
    }
  }

  line() {
    if (!this.hasLineTarget || this.lineTarget.disabled) return

    const name = Array.from(this.nameValue.replace(/\s+/g, " ")).slice(0, 40).join("")
    const expires = new Intl.DateTimeFormat("ja-JP", {
      month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", timeZone: "Asia/Tokyo"
    }).format(this.expiresValue * 1000)
    const message = [
      "🌿 ナレハブ", "", name + "です！",
      "チームへの招待をお願いします。", "",
      "【招待用ID】", this.codeTarget.textContent.trim(),
      "", "発行から24時間有効（" + expires + "まで・日本時間）"
    ].join("\n")
    // Build the external URL only after a deliberate click. No prefetch of private IDs.
    window.location.assign("https://line.me/R/share?text=" + encodeURIComponent(message))
  }

  receiveScan = () => {
    const code = takeInvitationFragment()
    if (!code || !this.hasScanHintTarget) return

    this.scan?.abort()
    this.scanHintTarget.hidden = false
    if (this.signedOutValue) {
      this.scanHintTarget.textContent = "代表者のアカウントでログイン後、QRコードをもう一度読み取ってください。"
    } else if (!this.hasTeamTarget) {
      this.scanHintTarget.textContent = "招待できるのはチームの代表者です。"
    } else {
      this.scanHintTarget.textContent = "QRコードを読み取りました。招待先のチームで「仲間を招待する」を選んでください。"
      this.scan = new AbortController()
      for (const link of this.teamTargets) {
        link.addEventListener("click", event => {
          event.preventDefault()
          const url = new URL(link.href)
          if (url.origin !== window.location.origin) return
          url.hash = "invite=" + code
          window.location.assign(url.href)
        }, { signal: this.scan.signal })
      }
    }
  }
}
