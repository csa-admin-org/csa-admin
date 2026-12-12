export function syncPreviewTriggerName(input) {
  const trigger = input.closest("[data-preview-name]")
  if (!trigger) return

  const label = trigger.dataset.previewName
  const value = input.value.trim()
  if (value === "") {
    trigger.setAttribute("aria-label", label)
    return
  }

  const name = label.endsWith(".") ? label.slice(0, -1) : label
  trigger.setAttribute("aria-label", `${name}: ${value}`)
}
