const EDGE = 12
const MOTION_TIMEOUT = 1200
const SETTLE_TIME = 110

export function trialViewport(target, bottomMargin = EDGE) {
  const view = window.visualViewport
  const offset = view?.offsetTop ?? 0
  const height = view?.height ?? window.innerHeight
  const margin = Math.max(EDGE, Number.parseFloat(getComputedStyle(target).scrollMarginBlockStart) || 0)
  const contracted = view && height < document.documentElement.clientHeight / view.scale - 24
  return { top: offset + margin, bottom: offset + height - bottomMargin, height, contracted }
}

export function trialRegionVisible(first, last = first, viewport = trialViewport(first), tolerance = 2) {
  const start = first.getBoundingClientRect()
  const end = last.getBoundingClientRect()
  const room = viewport.bottom - viewport.top
  // When a region is taller than the screen, keep its leading text visible.
  const height = Math.min(end.bottom - start.top, room)
  return height > 0 && start.top >= viewport.top - tolerance &&
    start.top + height <= viewport.bottom + tolerance
}

export function positionTrialViewport(first, options, done) {
  const { last = first, signal, smooth = true, center = false, align = false, nearest = false, bottomMargin } = options
  const deadline = performance.now() + MOTION_TIMEOUT
  let frame
  let scrolling = false
  let positioned = false
  let previous
  let stableSince

  const cancel = () => {
    cancelAnimationFrame(frame)
    if (scrolling) window.scrollTo({ top: window.scrollY, behavior: "instant" })
  }
  const position = (viewport, rect) => {
    const room = viewport.bottom - viewport.top
    const height = last.getBoundingClientRect().bottom - rect.top
    const inset = center ? Math.max(0, (room - height) / 2) : 0
    const delta = nearest && rect.top >= viewport.top ?
      last.getBoundingClientRect().bottom - viewport.bottom : rect.top - viewport.top - inset
    window.scrollTo({ top: window.scrollY + delta, behavior: smooth ? "smooth" : "instant" })
    scrolling = smooth
  }
  const settle = now => {
    if (signal.aborted) return
    const viewport = trialViewport(first, bottomMargin)
    const rect = first.getBoundingClientRect()
    const geometry = [window.scrollY, viewport.top, viewport.height, rect.top, last.getBoundingClientRect().bottom]
    if (!previous || geometry.some((value, index) => Math.abs(value - previous[index]) > 1)) {
      stableSince = now
      previous = geometry
    }
    const visible = trialRegionVisible(first, last, viewport)

    // Give the keyboard time to close before any movement. The deadline
    // reveals readable content if Safari cannot settle the viewport.
    if (!positioned && !viewport.contracted) {
      positioned = true
      if (align || !visible) {
        stableSince = now
        position(viewport, rect)
      }
    } else if (positioned && !viewport.contracted && visible && now - stableSince >= SETTLE_TIME) {
      signal.removeEventListener("abort", cancel)
      done(true)
      return
    }
    if (now >= deadline) {
      signal.removeEventListener("abort", cancel)
      cancel()
      done(false)
      return
    }
    frame = requestAnimationFrame(settle)
  }

  if (signal.aborted) return
  signal.addEventListener("abort", cancel, { once: true })
  frame = requestAnimationFrame(settle)
}
