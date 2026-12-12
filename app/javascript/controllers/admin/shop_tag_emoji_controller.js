import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "button", "glyph", "grid", "cell"]
  static values = { open: { type: Boolean, default: false } }

  connect() {
    this.refresh()
  }

  closeOnClickOutside(event) {
    if (!this.element.contains(event.target)) this.close()
  }

  closeOnEscape(event) {
    if (!this.openValue) return

    event.preventDefault()
    this.closeAndFocusButton()
  }

  toggle() {
    if (this.openValue) {
      this.close()
    } else {
      this.openAndFocusCell()
    }
  }

  onButtonKeydown(event) {
    if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return

    event.preventDefault()
    this.openAndFocusCell()
  }

  onGridKeydown(event) {
    const cells = this.cellTargets
    const index = cells.indexOf(document.activeElement)
    if (index === -1) return

    const cols = this.columnCount()
    let nextIndex = null

    switch (event.key) {
      case "ArrowRight":
        nextIndex = (index + 1) % cells.length
        break
      case "ArrowLeft":
        nextIndex = (index - 1 + cells.length) % cells.length
        break
      case "ArrowDown":
        nextIndex = index + cols < cells.length ? index + cols : index
        break
      case "ArrowUp":
        nextIndex = index - cols >= 0 ? index - cols : index
        break
      case "Home":
        nextIndex = 0
        break
      case "End":
        nextIndex = cells.length - 1
        break
      case "Escape":
        event.preventDefault()
        this.closeAndFocusButton()
        return
      case "Tab":
        this.close()
        return
      default:
        return
    }

    event.preventDefault()
    this.focusCellAt(nextIndex)
  }

  close() {
    this.openValue = false
  }

  closeAndFocusButton() {
    this.close()
    if (this.hasButtonTarget) this.buttonTarget.focus()
  }

  pick(event) {
    this.inputTarget.value = event.currentTarget.dataset.value
    this.refresh()
    this.closeAndFocusButton()
  }

  clear() {
    this.inputTarget.value = ""
    this.refresh()
    this.closeAndFocusButton()
  }

  paste(event) {
    const text = event.clipboardData?.getData("text")?.trim() ?? ""
    if (!text) return

    event.preventDefault()
    this.inputTarget.value = text
    this.refresh()
  }

  openAndFocusCell() {
    this.openValue = true
    this.gridTarget.classList.remove("is-hidden")
    if (this.hasButtonTarget) this.buttonTarget.setAttribute("aria-expanded", "true")
    this.markSelected()

    const current = this.inputTarget.value
    const selectedIndex = this.cellTargets.findIndex((cell) => cell.dataset.value === current)
    this.focusCellAt(selectedIndex >= 0 ? selectedIndex : 0)
  }

  focusCellAt(index) {
    const cells = this.cellTargets
    const target = cells[index]
    if (!target) return

    cells.forEach((cell, i) => {
      cell.tabIndex = i === index ? 0 : -1
    })
    target.focus()
  }

  columnCount() {
    if (!this.hasGridTarget) return 8

    const columns = getComputedStyle(this.gridTarget).gridTemplateColumns.trim().split(/\s+/).length
    return columns > 0 ? columns : 8
  }

  openValueChanged() {
    if (!this.hasGridTarget) return

    this.gridTarget.classList.toggle("is-hidden", !this.openValue)
    if (this.hasButtonTarget) {
      this.buttonTarget.setAttribute("aria-expanded", String(this.openValue))
    }
    if (this.openValue) this.markSelected()
  }

  refresh() {
    if (!this.hasInputTarget || !this.hasButtonTarget || !this.hasGlyphTarget) return

    const value = this.inputTarget.value
    this.glyphTarget.textContent = value
    this.buttonTarget.classList.toggle("is-empty", !value)
    this.markSelected()
  }

  markSelected() {
    if (!this.hasGridTarget) return

    const current = this.inputTarget.value
    let matchedIndex = -1
    this.cellTargets.forEach((cell, index) => {
      const selected = cell.dataset.value === current
      cell.classList.toggle("is-selected", selected)
      cell.setAttribute("aria-selected", String(selected))
      if (selected) matchedIndex = index
    })

    const activeIndex = matchedIndex >= 0 ? matchedIndex : 0
    this.cellTargets.forEach((cell, index) => {
      cell.tabIndex = index === activeIndex ? 0 : -1
    })
  }
}
