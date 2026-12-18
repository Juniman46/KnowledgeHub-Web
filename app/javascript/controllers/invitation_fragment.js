// A scan from the phone's own camera arrives as a fragment, never as a query parameter.
// Remove the code before the user follows another link or hands the phone back.
export function takeInvitationFragment() {
  const { hash, pathname, search } = window.location
  if (!hash.startsWith("#invite=")) return

  window.history.replaceState(window.history.state, "", pathname + search)
  return /^#invite=(KHQ-[0-9a-f]{32})$/.exec(hash)?.[1]
}
