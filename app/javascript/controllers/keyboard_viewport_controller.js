import { Controller } from "@hotwired/stimulus"

const editable = "textarea, input:not([type]), input:is([type=text], [type=search], [type=email], [type=password], [type=tel], [type=url], [type=number])"
const space = 12
const textareaMetrics = [
  "font-family", "font-size", "font-style", "font-weight", "line-height", "letter-spacing",
  "word-spacing", "tab-size", "text-indent", "direction", "padding-top", "padding-right",
  "padding-bottom", "padding-left"
]

export default class extends Controller {
  connect() {
    this.viewport = window.visualViewport
    this.listeners = new AbortController()
    const { signal } = this.listeners
    this.element.addEventListener("focusin", this.resume, { signal })
    this.element.addEventListener("focusout", this.schedule, { signal })
    this.element.addEventListener("input", this.resume, { signal })
    this.element.addEventListener("select", this.schedule, { signal })
    this.element.addEventListener("compositionstart", this.startComposition, { signal })
    this.element.addEventListener("compositionend", this.finishComposition, { signal })
    this.element.addEventListener("keydown", this.guardEnter, { capture: true, signal })
    this.element.addEventListener("pointerdown", this.beginTap, { passive: true, signal })
    this.element.addEventListener("click", this.endTap, { signal })
    window.addEventListener("pointerup", this.waitForClick, { signal })
    window.addEventListener("pointercancel", this.endTap, { signal })
    this.element.addEventListener("wheel", this.pauseForReading, { passive: true, signal })
    this.element.addEventListener("touchmove", this.manualScroll, { passive: true, signal })
    this.element.addEventListener("close", this.closedDialog, { capture: true, signal })
    this.element.addEventListener("toggle", this.schedule, { capture: true, signal })
    document.addEventListener("selectionchange", this.schedule, { signal })
    document.addEventListener("turbo:before-cache", this.reset, { signal })
    this.viewport?.addEventListener("resize", this.schedule, { signal })
    this.viewport?.addEventListener("scroll", this.schedule, { signal })
    window.addEventListener("resize", this.schedule, { signal })
    this.schedule()
  }

  disconnect() {
    this.listeners.abort()
    this.reset()
  }

  isEditor(field) {
    return field?.matches(editable) && !field.matches(":disabled, [readonly], [inputmode=none]")
  }

  isVisible(field) {
    return field.getClientRects().length && !field.closest("details:not([open]), [hidden]")
  }

  resume = (event) => {
    if (!this.isEditor(event.target)) return

    this.reading = false
    this.schedule()
  }

  startComposition = (event) => { this.composing = event.target }

  finishComposition = (event) => {
    this.composing = null
    this.resume(event)
  }

  guardEnter = (event) => {
    if (event.key !== "Enter" || !this.isEditor(event.target)) return
    if (!event.isComposing && event.keyCode !== 229 && this.composing !== event.target) return

    // Single-line editors otherwise submit the form. Leave multiline input to the IME.
    if (event.target.tagName === "INPUT") event.preventDefault()
    event.stopPropagation()
  }

  beginTap = (event) => {
    this.pauseForReading(event)
    clearTimeout(this.tapTimer)
    this.actionTap = !!this.scrollRoot && !!event.target.closest("button, a[href], input[type=submit]")
  }

  waitForClick = () => {
    if (this.actionTap) this.tapTimer = setTimeout(this.endTap, 250)
  }

  endTap = () => {
    if (!this.actionTap) return

    clearTimeout(this.tapTimer)
    this.actionTap = false
    this.schedule()
  }

  pauseForReading = (event) => {
    this.reading = !this.isEditor(event.target)
  }

  manualScroll = () => { this.reading = true }

  revealComment(event) {
    const details = event.currentTarget.parentElement
    if (details.open || event.defaultPrevented) return

    cancelAnimationFrame(this.revealFrame)
    this.revealFrame = requestAnimationFrame(() => {
      if (!details.open || !details.isConnected) return

      const form = details.querySelector("form")
      const field = form?.querySelector("textarea")
      const action = form?.querySelector("input[type=submit]")
      if (!field || !action) return

      const { offsetTop = 0, height = window.innerHeight } = this.viewport || {}
      const top = offsetTop + space
      const bottom = offsetTop + height - space
      const fieldTop = field.getBoundingClientRect().top
      const actionBottom = action.getBoundingClientRect().bottom
      if (actionBottom - fieldTop > bottom - top || fieldTop < top) {
        this.scroll(null, Math.floor(fieldTop - top))
      } else if (actionBottom > bottom) {
        this.scroll(null, Math.ceil(actionBottom - bottom))
      }
    })
  }

  closedDialog = (event) => {
    if (event.target === this.scrollRoot) this.clearSpace()
  }

  schedule = () => {
    if (!this.viewport || this.frame) return

    this.frame = requestAnimationFrame(() => {
      this.frame = null
      this.keepEditorVisible()
    })
  }

  reset = () => {
    cancelAnimationFrame(this.frame)
    cancelAnimationFrame(this.revealFrame)
    clearTimeout(this.tapTimer)
    this.frame = null
    this.composing = null
    this.reading = false
    this.actionTap = false
    this.clearSpace()
  }

  clearSpace() {
    if (!this.scrollRoot) return

    this.scrollRoot.removeAttribute("data-keyboard-dialog")
    this.scrollRoot.style.removeProperty("--keyboard-bottom-space")
    this.scrollRoot.style.removeProperty("--keyboard-viewport-top")
    this.scrollRoot.style.removeProperty("--keyboard-viewport-height")
    this.scrollRoot = null
    this.lastEditor = null
  }

  keepEditorVisible() {
    // Safari can resize during the tap. Keep the action's position through the click.
    if (this.actionTap) return

    const layoutHeight = document.documentElement.clientHeight
    const { height, offsetTop, scale } = this.viewport
    // Pinch zoom reduces the visible height by the scale even without a keyboard.
    const unobstructedHeight = layoutHeight / scale
    if (height >= unobstructedHeight - 1) {
      this.clearSpace()
      return
    }

    const field = document.activeElement
    // Keep the space through a button tap until the visual viewport recovers.
    if (!this.isEditor(field) || !this.isVisible(field)) {
      if (this.lastEditor && !this.isVisible(this.lastEditor)) this.clearSpace()
      return
    }

    const dialog = field.closest("dialog[open]")
    const scope = dialog || this.element
    if (scope !== this.scrollRoot) this.clearSpace()
    this.scrollRoot = scope
    this.lastEditor = field
    if (dialog) {
      dialog.setAttribute("data-keyboard-dialog", "")
      dialog.style.setProperty("--keyboard-viewport-top", `${offsetTop}px`)
      dialog.style.setProperty("--keyboard-viewport-height", `${height}px`)
    } else {
      scope.style.setProperty("--keyboard-bottom-space", `${layoutHeight - height + space}px`)
    }
    if (this.reading) return

    // Client rects and visualViewport offsets both use layout-viewport coordinates.
    const headerBottom = dialog?.querySelector("[data-keyboard-sticky]")?.getBoundingClientRect().bottom
    const top = Math.max(offsetTop, headerBottom || 0) + space
    const bottom = offsetTop + height - space
    if (bottom <= top) return

    const rect = field.getBoundingClientRect()
    const room = bottom - top
    const action = this.actionBottom(field, scope)
    const pairEditor = field.form?.hasAttribute("data-keyboard-paired")
    const withAction = Math.max(rect.bottom, action)
    const useCaret = field.tagName === "TEXTAREA" && (rect.height > room || (pairEditor && withAction - rect.top > room))
    const target = useCaret ? this.caretBounds(field, rect) : { top: rect.top, bottom: rect.bottom }
    if ((pairEditor || !useCaret) && action - target.top <= room) target.bottom = Math.max(target.bottom, action)
    if (target.bottom > bottom) this.scroll(dialog, Math.ceil(target.bottom - bottom))
    else if (target.top < top) this.scroll(dialog, Math.floor(target.top - top))
  }

  actionBottom(field, scope) {
    if (!field.form || (this.composing === field && !field.form.hasAttribute("data-keyboard-paired"))) return -Infinity

    const actions = Array.from(field.form.elements).filter((control) => control.type === "submit" &&
      scope.contains(control) && !control.matches(":disabled, [aria-disabled=true]") && this.isVisible(control))
    return actions.length === 1 ? actions[0].getBoundingClientRect().bottom : -Infinity
  }

  scroll(dialog, amount) {
    if (dialog) dialog.scrollTop += amount
    else window.scrollBy({ top: amount, behavior: "instant" })
  }

  caretBounds(field, rect) {
    const mirror = document.createElement("div")
    const marker = document.createElement("span")
    const style = getComputedStyle(field)
    for (const property of textareaMetrics) mirror.style.setProperty(property, style.getPropertyValue(property))
    mirror.className = "keyboard-caret-measure"
    mirror.style.width = `${field.clientWidth}px`
    mirror.style.whiteSpace = field.wrap === "off" ? "pre" : "pre-wrap"

    const point = field.selectionDirection === "backward" ? field.selectionStart : field.selectionEnd
    marker.textContent = "\u200b"
    mirror.append(field.value.slice(0, point), marker, field.value.slice(point))
    this.element.append(mirror)
    const caret = marker.getBoundingClientRect()
    const within = caret.top - mirror.getBoundingClientRect().top
    mirror.remove()

    if (within < field.scrollTop) field.scrollTop = within
    else if (within + caret.height > field.scrollTop + field.clientHeight) {
      field.scrollTop = within + caret.height - field.clientHeight
    }
    const top = rect.top + field.clientTop + within - field.scrollTop
    return { top, bottom: top + caret.height }
  }
}
