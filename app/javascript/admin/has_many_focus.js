const FOCUSABLE_SELECTOR = [
  'input:not([type="hidden"]):not([disabled]):not([tabindex="-1"])',
  'select:not([disabled]):not([tabindex="-1"])',
  'textarea:not([disabled]):not([tabindex="-1"])',
  '[contenteditable="true"]',
  '[contenteditable="plaintext-only"]'
].join(", ")

export function firstFocusableIn(container) {
  for (const element of container.querySelectorAll(FOCUSABLE_SELECTOR)) {
    if (element.offsetParent !== null) return element
  }
  return null
}

// ActiveAdmin's has_many.js inserts the new fieldset immediately before the
// clicked .has-many-add button. Defer one frame so Stimulus controllers (like
// searchable-select) finish enhancing the inserted controls first.
document.addEventListener("click", (event) => {
  const addLink = event.target.closest?.("form .has-many-add")
  if (!addLink) return

  requestAnimationFrame(() => {
    const addedFieldset = addLink.previousElementSibling
    if (!addedFieldset?.matches("fieldset.has-many-fields")) return

    firstFocusableIn(addedFieldset)?.focus()
  })
})

// Move focus predictably when removing a has_many row before the button is
// detached from the DOM by ActiveAdmin's remove handler.
document.addEventListener(
  "click",
  (event) => {
    const removeLink = event.target.closest?.("form .has-many-remove")
    if (!removeLink) return

    const container = removeLink.closest(".has-many-container")
    const fieldset = removeLink.closest("fieldset.has-many-fields")
    if (!container || !fieldset) return

    const fieldsets = [...container.querySelectorAll(":scope > fieldset.has-many-fields")]
    const index = fieldsets.indexOf(fieldset)
    const nextFieldset = fieldsets[index + 1] || null
    const prevFieldset = fieldsets[index - 1] || null

    requestAnimationFrame(() => {
      const target =
        (nextFieldset && firstFocusableIn(nextFieldset)) ||
        (prevFieldset && firstFocusableIn(prevFieldset)) ||
        container.querySelector(".has-many-add")
      target?.focus()
    })
  },
  true
)
