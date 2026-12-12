import { Controller } from "@hotwired/stimulus"
import { focusableElements, isVisible, trapTabKey } from "admin/focus_trap"

export default class extends Controller {
  static targets = ["trigger", "overlay", "panel", "content", "close"]
  static values = { sourceSelector: String }

  connect() {
    if (!this.moving) {
      this.isOpen = false
      this.previousActiveElement = null
      this.closeTimer = null
      this.transitionEndHandler = null
    }

    if (this.hasSourceSelectorValue) {
      this.sourceElement = document.querySelector(this.sourceSelectorValue)
    }

    this.mediaQuery = window.matchMedia("(width < 64rem)")
    this.boundMediaChange ||= this.handleMediaChange.bind(this)
    this.mediaQuery.addEventListener("change", this.boundMediaChange)

    // Stimulus disconnects and reconnects when the element moves. The follow-up
    // connect must not move it again.
    if (this.moving) {
      this.moving = false
      this.watchToolbarFit()
      return
    }

    this.handleMediaChange()
    this.watchToolbarFit()
  }

  disconnect() {
    if (this.mediaQuery) {
      this.mediaQuery.removeEventListener("change", this.boundMediaChange)
    }
    if (this.moving) return

    this.teardownToolbarFit()
    this.closeImmediately()
    this.restoreContent()
    this.restoreDrawer()
  }

  handleMediaChange() {
    if (this.mediaQuery.matches) {
      this.moveContent()
      this.relocateDrawer()
    } else {
      this.closeImmediately()
      this.restoreContent()
      this.restoreDrawer()
    }
    this.watchToolbarFit()
  }

  prepareCache() {
    this.closeImmediately()
    this.restoreDrawer()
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

  // Below 64rem the filters trigger joins the index toolbar, on the right.
  // The controller element moves with it so the button action stays inside.
  relocateDrawer() {
    if (!this.element.classList.contains("mobile-drawer-filters")) return
    if (this.drawerHome) return

    const grid = this.element.closest(".admin-grid")
    const destination =
      grid?.querySelector(".index-data-table-toolbar") || grid?.querySelector(".scopes")
    if (!destination || destination.contains(this.element)) return

    this.drawerHome = this.element.parentElement
    this.drawerNext = this.element.nextSibling
    this.moving = true
    destination.append(this.element)
  }

  restoreDrawer() {
    if (!this.drawerHome) return

    this.teardownToolbarFit()
    const home = this.drawerHome
    const next = this.drawerNext
    this.drawerHome = null
    this.drawerNext = null
    this.moving = true
    home.insertBefore(this.element, next)
  }

  watchToolbarFit() {
    if (!this.element.classList.contains("mobile-drawer-filters")) return

    const toolbar =
      this.element.closest(".admin-grid")?.querySelector(".index-data-table-toolbar") || null
    if (this.toolbar !== toolbar) {
      this.toolbarFitObserver?.disconnect()
      this.toolbar = toolbar
      if (toolbar) {
        this.toolbarFitObserver = new ResizeObserver(() => this.updateToolbarFit())
        this.toolbarFitObserver.observe(toolbar)
      }
    }
    this.updateToolbarFit()
  }

  teardownToolbarFit() {
    this.toolbarFitObserver?.disconnect()
    this.toolbarFitObserver = null
    this.toolbar?.classList.remove("is-toolbar-stacked")
    this.toolbar = null
  }

  // One row when the chips fit beside batch actions and the filters trigger.
  // Otherwise those controls move above the scopes, and the chips use the full width.
  updateToolbarFit() {
    const toolbar = this.toolbar
    if (!toolbar?.isConnected) return

    const scopes = toolbar.querySelector(":scope > .scopes")
    const groups = scopes ? [...scopes.querySelectorAll(":scope > .index-button-group")] : []
    if (!scopes || groups.length === 0) {
      toolbar.classList.remove("is-toolbar-stacked")
      return
    }

    const scopesGap = this.usedGap(scopes)
    const scopesWidth = groups.reduce((sum, group, index) => {
      return sum + group.offsetWidth + (index > 0 ? scopesGap : 0)
    }, 0)
    const batch = toolbar.querySelector(":scope > .batch-actions-dropdown")
    const filters = toolbar.querySelector(":scope > .mobile-drawer-filters")
    const siblings = [batch, scopes, filters].filter(Boolean)
    const reserved = siblings.reduce((sum, sibling) => {
      return sum + (sibling === scopes ? 0 : sibling.offsetWidth)
    }, 0)
    const available =
      toolbar.clientWidth - reserved - this.usedGap(toolbar) * Math.max(0, siblings.length - 1)

    toolbar.classList.toggle("is-toolbar-stacked", scopesWidth > available + 1)
  }

  usedGap(element) {
    const gap = parseFloat(getComputedStyle(element).columnGap)
    return Number.isFinite(gap) ? gap : 0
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
