import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["button", "label", "iconSlot", "dropdown", "input", "option"]
  static values = { open: { type: Boolean, default: false } }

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
      this.openAndFocusOption()
    }
  }

  onButtonKeydown(event) {
    switch (event.key) {
      case "ArrowDown":
        event.preventDefault()
        if (this.openValue) {
          this.focusOptionAt(0)
        } else {
          this.openAndFocusOption()
        }
        break
      case "ArrowUp":
        event.preventDefault()
        if (this.openValue) {
          this.focusOptionAt(this.optionTargets.length - 1)
        } else {
          this.openAndFocusOption()
        }
        break
      case "Home":
        if (!this.openValue) return
        event.preventDefault()
        this.focusOptionAt(0)
        break
      case "End":
        if (!this.openValue) return
        event.preventDefault()
        this.focusOptionAt(this.optionTargets.length - 1)
        break
    }
  }

  onOptionKeydown(event) {
    const options = this.optionTargets
    const index = options.indexOf(event.currentTarget)
    if (index === -1) return

    switch (event.key) {
      case "ArrowDown":
        event.preventDefault()
        this.focusOptionAt((index + 1) % options.length)
        break
      case "ArrowUp":
        event.preventDefault()
        this.focusOptionAt((index - 1 + options.length) % options.length)
        break
      case "Home":
        event.preventDefault()
        this.focusOptionAt(0)
        break
      case "End":
        event.preventDefault()
        this.focusOptionAt(options.length - 1)
        break
      case "Enter":
      case " ":
        event.preventDefault()
        this.selectOption(event.currentTarget)
        break
      case "Escape":
        event.preventDefault()
        this.closeAndFocusButton()
        break
      case "Tab":
        this.close()
        break
    }
  }

  select(event) {
    this.selectOption(event.currentTarget)
  }

  selectOption(option) {
    const value = option.dataset.value
    const label = option.dataset.label

    this.inputTarget.value = value
    this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
    this.labelTarget.textContent = label

    const newIcon = option.querySelector("svg")
    if (newIcon) {
      this.iconSlotTarget.innerHTML = ""
      this.iconSlotTarget.appendChild(newIcon.cloneNode(true))
    }

    this.optionTargets.forEach((opt) => {
      const selected = opt.dataset.value === value
      opt.classList.toggle("is-selected", selected)
      opt.setAttribute("aria-selected", String(selected))
    })

    this.closeAndFocusButton()
  }

  openAndFocusOption() {
    this.openValue = true
    this.dropdownTarget.classList.remove("is-hidden")
    if (this.hasButtonTarget) this.buttonTarget.setAttribute("aria-expanded", "true")

    const selectedIndex = this.optionTargets.findIndex(
      (opt) => opt.dataset.value === this.inputTarget.value
    )
    this.focusOptionAt(selectedIndex >= 0 ? selectedIndex : 0)
  }

  focusOptionAt(index) {
    const option = this.optionTargets[index]
    if (option) option.focus()
  }

  close() {
    this.openValue = false
  }

  closeAndFocusButton() {
    this.close()
    if (this.hasButtonTarget) this.buttonTarget.focus()
  }

  openValueChanged() {
    this.dropdownTarget.classList.toggle("is-hidden", !this.openValue)
    if (this.hasButtonTarget) {
      this.buttonTarget.setAttribute("aria-expanded", String(this.openValue))
    }
  }
}
