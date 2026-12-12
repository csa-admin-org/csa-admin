import { Controller } from "@hotwired/stimulus"
import { focusableElements, trapTabKey } from "admin/focus_trap"

export default class extends Controller {
  static targets = ["toggle", "nav", "label"]
  static values = {
    openLabel: String,
    closeLabel: String
  }

  connect() {
    this.mediaQuery = window.matchMedia("(width >= 48rem)")
    this.handleMediaChange = () => {
      if (this.mediaQuery.matches) {
        this.close({ restoreFocus: false })
      }
    }
    this.mediaQuery.addEventListener("change", this.handleMediaChange)
  }

  disconnect() {
    this.mediaQuery?.removeEventListener("change", this.handleMediaChange)
    this.close({ restoreFocus: false })
  }

  toggle() {
    if (this.isOpen) {
      this.close()
    } else {
      this.open()
    }
  }

  open() {
    document.body.classList.add("admin-nav-open", "is-scroll-locked")
    this.toggleTarget.setAttribute("aria-expanded", "true")
    if (this.hasLabelTarget && this.hasCloseLabelValue) {
      this.labelTarget.textContent = this.closeLabelValue
    }

    requestAnimationFrame(() => {
      if (!this.isOpen) return
      const firstFocusable = focusableElements(this.navTarget)[0]
      ;(firstFocusable || this.navTarget).focus()
    })
  }

  close({ restoreFocus = true } = {}) {
    if (!this.isOpen) return

    document.body.classList.remove("admin-nav-open")
    if (!document.querySelector(".mobile-drawer-overlay.open")) {
      document.body.classList.remove("is-scroll-locked")
    }
    this.toggleTarget.setAttribute("aria-expanded", "false")
    if (this.hasLabelTarget && this.hasOpenLabelValue) {
      this.labelTarget.textContent = this.openLabelValue
    }

    if (restoreFocus && this.hasToggleTarget) {
      this.toggleTarget.focus()
    }
  }

  closeOnEscape(event) {
    if (!this.isOpen) return

    event.preventDefault()
    this.close({ restoreFocus: true })
  }

  closeOnOutside(event) {
    if (!this.isOpen) return

    if (!this.navTarget.contains(event.target) && !this.toggleTarget.contains(event.target)) {
      this.close({ restoreFocus: false })
    }
  }

  closeOnNavigate() {
    this.close({ restoreFocus: false })
  }

  trapFocus(event) {
    if (!this.isOpen) return

    const elements = [this.toggleTarget, ...focusableElements(this.navTarget)]
    trapTabKey(event, elements, this.navTarget)
  }

  get isOpen() {
    return document.body.classList.contains("admin-nav-open")
  }
}
