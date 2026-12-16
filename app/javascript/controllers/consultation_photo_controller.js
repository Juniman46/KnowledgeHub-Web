import { Controller } from "@hotwired/stimulus"

const maxPhotoBytes = 5 * 1024 * 1024
class PhotoFeedback extends Error {}

export default class extends Controller {
  static targets = [
    "editor", "fields", "picker", "file", "fileLabel", "thumbnail", "remove", "error", "confirmButton",
    "preview", "heading", "confirmedCategory", "confirmedTitle", "confirmedBody", "image", "token"
  ]

  connect() {
    this.pickerTarget.hidden = false
    this.fileTarget.disabled = false
    this.change()
  }

  disconnect() {
    this.request?.abort()
    this.clearPreview()
    this.clearThumbnail()
    this.fileTarget.disabled = true
    this.pickerTarget.hidden = true
  }

  change() {
    const file = this.fileTarget.files[0]
    const error = file ? this.fileError(file) : ""
    this.removeTarget.hidden = !file
    this.fileLabelTarget.textContent = file ? "写真を変更" : "写真を選ぶ"
    this.showError(error)
    this.clearThumbnail()
    if (file && !error) {
      this.thumbnailUrl = URL.createObjectURL(file)
      this.thumbnailTarget.src = this.thumbnailUrl
    }
  }

  showThumbnail() {
    this.thumbnailTarget.hidden = !this.thumbnailTarget.naturalWidth
  }

  clearThumbnail() {
    if (this.thumbnailUrl) URL.revokeObjectURL(this.thumbnailUrl)
    this.thumbnailUrl = null
    this.thumbnailTarget.hidden = true
    this.thumbnailTarget.removeAttribute("src")
  }

  removePhoto() {
    this.fileTarget.value = ""
    this.edit()
    this.change()
    this.fileTarget.focus()
  }

  edit() {
    this.clearPreview()
    this.previewTarget.hidden = true
    this.editorTarget.hidden = false
    this.confirmButtonTarget.focus()
  }

  async confirm(event) {
    const file = this.fileTarget.files[0]
    if (!file) return // Text-only submissions keep the existing server-rendered flow.

    event.preventDefault()
    if (this.request) return

    const error = this.fileError(file)
    this.showError(error)
    if (error) return

    const form = event.currentTarget
    // The file belongs to the final multipart form, so this contains only text fields.
    const fields = new FormData(form)
    const request = new AbortController()
    this.request = request
    this.fieldsTarget.disabled = true
    form.setAttribute("aria-busy", "true")

    try {
      const digest = await crypto.subtle.digest("SHA-256", await file.arrayBuffer())
      fields.set("consultation[photo_digest]",
        Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join(""))

      const response = await fetch(form.action, {
        method: "POST", body: fields, signal: request.signal,
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" }
      })
      if (!response.headers.get("content-type")?.includes("application/json")) {
        throw new PhotoFeedback("確認画面を開けませんでした。ログイン状態と通信を確認してください。")
      }
      const result = await response.json()
      if (!response.ok || !result.confirmation) {
        throw new PhotoFeedback(result.errors?.join("。") || "投稿内容を確認できませんでした。入力内容を確認してください。")
      }

      this.imageUrl = URL.createObjectURL(file)
      this.imageTarget.src = this.imageUrl
      try {
        await this.imageTarget.decode()
      } catch {
        throw new PhotoFeedback("写真を表示できませんでした。別のJPEGまたはPNGを選んでください。")
      }
      if (request.signal.aborted || this.fileTarget.files[0] !== file) return

      this.confirmedCategoryTarget.textContent = result.category
      this.confirmedTitleTarget.textContent = fields.get("consultation[title]")
      this.confirmedBodyTarget.textContent = fields.get("consultation[body]")
      this.tokenTarget.value = result.confirmation
      this.editorTarget.hidden = true
      this.previewTarget.hidden = false
      this.headingTarget.focus()
    } catch (error) {
      this.clearPreview()
      if (!request.signal.aborted) {
        this.showError(error instanceof PhotoFeedback ? error.message : "写真を確認できませんでした。通信を確認して再度お試しください。")
      }
    } finally {
      this.request = null
      this.fieldsTarget.disabled = false
      form.removeAttribute("aria-busy")
    }
  }

  fileError(file) {
    if (!["image/jpeg", "image/png"].includes(file.type)) return "JPEGまたはPNGの写真を選んでください。"
    if (!file.size || file.size > maxPhotoBytes) return "空ではない5 MiB以下の写真を選んでください。"
    if (!window.crypto?.subtle) return "このブラウザーでは写真を確認できません。写真を外すと本文だけで投稿できます。"
    return ""
  }

  clearPreview() {
    if (this.imageUrl) URL.revokeObjectURL(this.imageUrl)
    this.imageUrl = null
    this.imageTarget.removeAttribute("src")
    this.tokenTarget.value = ""
  }

  showError(message) {
    this.errorTarget.textContent = message
    this.errorTarget.hidden = !message
  }
}
