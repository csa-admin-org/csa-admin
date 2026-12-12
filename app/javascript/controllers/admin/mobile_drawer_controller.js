import { Controller } from "@hotwired/stimulus"
import { focusableElements, isVisible, trapTabKey } from "admin/focus_trap"

export default class extends Controller {
  static targets = ["trigger", "overlay", "panel", "content", "close"]
  static values = { sourceSelector: String }

  connect() {
    this.isOpen = false
    this.previousActiveElement = null
    this.closeTimer = null
    this.transitionEndHandler = null

    if (this.hasSourceSelectorValue) {
      this.sourceElement = document.querySelector(this.sourceSelectorValue)
    }

    this.mediaQuery = window.matchMedia("(max-width: 1023px)")
    this.handleMediaChange = this.handleMediaChange.bind(this)
    this.mediaQuery.addEventListener("change", this.handleMediaChange)
    this.handleMediaChange()
  }

  disconnect() {
    if (this.mediaQuery) {
      this.mediaQuery.removeEventListener("change", this.handleMediaChange)
    }
    this.closeImmediately()
    this.restoreContent()
  }

  handleMediaChange() {
    if (this.mediaQuery.matches) {
      this.moveContent()
    } else {
      this.closeImmediately()
      this.restoreContent()
    }
  }

  moveContent() {
    if (!this.sourceElement || !this.hasContentTarget) return
    if (this.contentTarget.children.length > 0) return

    this.contentTarget.append(...this.sourceElement.children)
    this.sourceElement.closest("[id$='_sidebar_section']")?.classList.add("is-hidden")
  }

  restoreContent() {
    if (!this.sourceElement || !this.hasContentTarget) return
    if (this.contentTarget.children.length === 0) return

    this.sourceElement.append(...this.contentTarget.children)
    this.sourceElement.closest("[id$='_sidebar_section']")?.classList.remove("is-hidden")
  }

  open(event) {
    if (this.isOpen) return

    this.clearCloseCallbacks()
    this.previousActiveElement = event?.currentTarget || document.activeElement
    this.isOpen = true

    this.overlayTarget.classList.remove("is-hidden")
    // Force reflow before adding transition classes
    void this.overlayTarget.offsetHeight
    this.overlayTarget.classList.add("open")
    this.panelTarget.classList.add("open")
    document.body.classList.add("is-scroll-locked")
    if (this.hasTriggerTarget) {
      this.triggerTarget.setAttribute("aria-expanded", "true")
    }

    requestAnimationFrame(() => {
      if (!this.isOpen) return
      const initialFocus =
        this.hasCloseTarget && isVisible(this.closeTarget)
          ? this.closeTarget
          : focusableElements(this.panelTarget)[0]
      ;(initialFocus || this.panelTarget).focus()
    })
  }

  close(event, { restoreFocus = true } = {}) {
    if (!this.isOpen) return

    if (event?.type === "keydown") {
      event.preventDefault()
    }

    this.isOpen = false
    this.clearCloseCallbacks()
    this.overlayTarget.classList.remove("open")
    this.panelTarget.classList.remove("open")
    if (this.hasTriggerTarget) {
      this.triggerTarget.setAttribute("aria-expanded", "false")
    }

    const finishClose = () => {
      this.clearCloseCallbacks()
      if (!this.isOpen) {
        this.overlayTarget.classList.add("is-hidden")
        this.unlockScrollIfIdle()
      }
    }

    this.transitionEndHandler = (transitionEvent) => {
      if (transitionEvent.target === this.overlayTarget) {
        finishClose()
      }
    }
    this.overlayTarget.addEventListener("transitionend", this.transitionEndHandler)

    // Fallback in case transitionend doesn't fire
    this.closeTimer = setTimeout(finishClose, 300)

    if (restoreFocus) {
      this.restoreFocus()
    } else {
      this.previousActiveElement = null
    }
  }

  closeImmediately() {
    this.clearCloseCallbacks()
    if (!this.isOpen && this.overlayTarget.classList.contains("is-hidden")) return

    this.isOpen = false
    this.overlayTarget.classList.remove("open")
    this.panelTarget.classList.remove("open")
    this.overlayTarget.classList.add("is-hidden")
    if (this.hasTriggerTarget) {
      this.triggerTarget.setAttribute("aria-expanded", "false")
    }
    this.unlockScrollIfIdle()
    this.previousActiveElement = null
  }

  trapFocus(event) {
    if (!this.isOpen) return

    trapTabKey(event, focusableElements(this.panelTarget), this.panelTarget)
  }

  closeOnOutside(event) {
    if (event.target === this.overlayTarget) {
      this.close(event)
    }
  }

  navigate() {
    this.close(null, { restoreFocus: false })
  }

  restoreFocus() {
    const target =
      this.previousActiveElement && isVisible(this.previousActiveElement)
        ? this.previousActiveElement
        : this.hasTriggerTarget && isVisible(this.triggerTarget)
          ? this.triggerTarget
          : null

    this.previousActiveElement = null
    target?.focus()
  }

  unlockScrollIfIdle() {
    if (
      !document.body.classList.contains("admin-nav-open") &&
      !document.querySelector(".mobile-drawer-overlay.open")
    ) {
      document.body.classList.remove("is-scroll-locked")
    }
  }

  clearCloseCallbacks() {
    if (this.closeTimer) {
      clearTimeout(this.closeTimer)
      this.closeTimer = null
    }
    if (this.transitionEndHandler) {
      this.overlayTarget.removeEventListener("transitionend", this.transitionEndHandler)
      this.transitionEndHandler = null
    }
  }
}
