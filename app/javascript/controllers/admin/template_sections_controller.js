import { Controller } from "@hotwired/stimulus"
import { firstFocusableIn } from "admin/has_many_focus"

export default class extends Controller {
  static targets = ["list", "row", "feedEnabled", "publicField"]

  static values = {
    nextIndex: { type: Number, default: 0 }
  }

  connect() {
    if (this.nextIndexValue < this.rowTargets.length) {
      this.nextIndexValue = this.rowTargets.length
    }
    this.syncPositions()
    this.syncFeedVisibility()
  }

  add(event) {
    event.preventDefault()
    const templateHtml = event.currentTarget.dataset.templateHtml
    if (!templateHtml || !this.hasListTarget) return

    const index = this.nextIndexValue++
    const html = templateHtml.replace(/NEW_SECTION_RECORD/g, String(index))
    const wrapper = document.createElement("div")
    wrapper.innerHTML = html.trim()
    const fieldset = wrapper.firstElementChild
    if (!fieldset) return

    this.listTarget.appendChild(fieldset)
    this.syncPositions()
    this.syncFeedVisibility()
    this.#triggerPreview()

    requestAnimationFrame(() => {
      firstFocusableIn(fieldset)?.focus()
    })
  }

  remove(event) {
    event.preventDefault()
    const row = event.currentTarget.closest("fieldset.has-many-fields")
    if (!row) return

    const rows = this.rowTargets
    const index = rows.indexOf(row)
    const nextRow = rows[index + 1] || null
    const prevRow = rows[index - 1] || null

    const idInput = row.querySelector('input[name$="[id]"]')
    const destroyInput = row.querySelector('input[name$="[_destroy]"]')

    if (idInput?.value && destroyInput) {
      destroyInput.value = "1"
      row.hidden = true
      row.removeAttribute("data-template-sections-target")
      row.querySelectorAll("[required]").forEach((el) => el.removeAttribute("required"))
    } else {
      row.remove()
    }

    this.syncPositions()
    this.#triggerPreview()

    requestAnimationFrame(() => {
      const target =
        (nextRow && firstFocusableIn(nextRow)) ||
        (prevRow && firstFocusableIn(prevRow)) ||
        this.element.querySelector(".template-sections-add")
      target?.focus()
    })
  }

  moveUp(event) {
    event.preventDefault()
    const button = event.currentTarget
    const row = button.closest("fieldset.has-many-fields")
    const rows = this.rowTargets
    const index = rows.indexOf(row)
    const prev = index > 0 ? rows[index - 1] : null
    if (!row || !prev) return

    prev.before(row)
    this.syncPositions()
    this.#triggerPreview()
    requestAnimationFrame(() => button.focus())
  }

  moveDown(event) {
    event.preventDefault()
    const button = event.currentTarget
    const row = button.closest("fieldset.has-many-fields")
    const rows = this.rowTargets
    const index = rows.indexOf(row)
    const next = index >= 0 && index < rows.length - 1 ? rows[index + 1] : null
    if (!row || !next) return

    next.after(row)
    this.syncPositions()
    this.#triggerPreview()
    requestAnimationFrame(() => button.focus())
  }

  syncFeedVisibility() {
    const enabled = this.hasFeedEnabledTarget && this.feedEnabledTarget.checked
    for (const field of this.publicFieldTargets) {
      field.hidden = !enabled
    }
  }

  syncPositions() {
    const rows = this.rowTargets
    rows.forEach((row, index) => {
      const posInput = row.querySelector('input[name$="[position]"]')
      if (posInput) posInput.value = String(index)

      const upBtn = row.querySelector('[data-action*="template-sections#moveUp"]')
      const downBtn = row.querySelector('[data-action*="template-sections#moveDown"]')
      if (upBtn) upBtn.disabled = index === 0
      if (downBtn) downBtn.disabled = index === rows.length - 1
    })
  }

  #triggerPreview() {
    const codeEditor = this.application.getControllerForElementAndIdentifier(
      this.element,
      "code-editor"
    )
    codeEditor?.updatePreview()
  }
}
