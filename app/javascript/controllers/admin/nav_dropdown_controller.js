import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["toggle", "menu"]

  connect() {
    this.isOpen = false
    this.lastPointerType = null
  }

  disconnect() {
    this.close()
  }

  rememberPointer(event) {
    this.lastPointerType = event.pointerType
  }

  handleParentClick(event) {
    if (!this.isTouchInteraction(event)) return

    if (!this.isOpen) {
      event.preventDefault()
      this.open()
    }
  }

  toggle(event) {
    event.preventDefault()

    if (this.isOpen) {
      this.close()
      if (this.element.matches(":hover")) {
        this.element.classList.add("is-dismissed")
      }
    } else {
      this.open()
    }
  }

  open() {
    this.element.classList.remove("is-dismissed")
    this.isOpen = true
    this.element.classList.add("is-open")
    this.toggleTarget.setAttribute("aria-expanded", "true")
    this.alignMenu()
    this.dispatch("opened")
  }

  close() {
    if (!this.isOpen && !this.element.classList.contains("is-open")) return

    this.isOpen = false
    this.element.classList.remove("is-open")
    this.toggleTarget.setAttribute("aria-expanded", "false")
  }

  openAndFocusFirst(event) {
    event.preventDefault()
    event.stopPropagation()
    this.open()
    this.focusMenuItem(0)
  }

  closeOnEscape(event) {
    const hovered =
      this.element.matches(":hover") && !this.element.classList.contains("is-dismissed")
    if (!this.isOpen && !hovered) return

    const focusInside = this.element.contains(document.activeElement)
    event.preventDefault()
    this.close()
    if (hovered) {
      this.element.classList.add("is-dismissed")
    }
    if (focusInside) {
      this.toggleTarget.focus()
    }
  }

  handleKeydown(event) {
    if (!this.menuTarget.contains(document.activeElement)) return

    const items = this.menuItems
    if (items.length === 0) return

    const currentIndex = items.indexOf(document.activeElement)

    switch (event.key) {
      case "ArrowDown":
        event.preventDefault()
        this.focusMenuItem((currentIndex + 1) % items.length)
        break
      case "ArrowUp":
        event.preventDefault()
        this.focusMenuItem((currentIndex - 1 + items.length) % items.length)
        break
      case "Home":
        event.preventDefault()
        this.focusMenuItem(0)
        break
      case "End":
        event.preventDefault()
        this.focusMenuItem(items.length - 1)
        break
    }
  }

  handleFocusOut(event) {
    if (!this.isOpen) return
    if (event.relatedTarget && !this.element.contains(event.relatedTarget)) {
      this.close()
    }
  }

  closeOnOutside(event) {
    if (!this.isOpen) return
    if (!this.element.contains(event.target)) {
      this.close()
    }
  }

  closeIfOther(event) {
    if (event.target !== this.element) {
      this.close()
    }
  }

  handleMouseEnter() {
    this.element.classList.remove("is-dismissed")
    this.alignMenu()
  }

  handleMouseLeave() {
    this.element.classList.remove("is-dismissed")
  }

  alignMenu() {
    if (!this.hasMenuTarget) return
    if (window.getComputedStyle(this.menuTarget).display === "none") return

    this.menuTarget.classList.remove("is-end-aligned")
    const rect = this.menuTarget.getBoundingClientRect()
    const overflows = document.dir === "rtl" ? rect.left < 8 : rect.right > window.innerWidth - 8
    if (overflows) {
      this.menuTarget.classList.add("is-end-aligned")
    }
  }

  focusMenuItem(index) {
    const item = this.menuItems[index]
    if (item) item.focus()
  }

  get menuItems() {
    return Array.from(this.menuTarget.querySelectorAll("a[href]"))
  }

  isTouchInteraction(event) {
    if (this.lastPointerType === "touch") return true
    if (this.lastPointerType === "mouse" || event.detail === 0) return false
    return window.matchMedia("(hover: none)").matches
  }
}
