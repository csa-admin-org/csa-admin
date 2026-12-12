import { Controller } from "@hotwired/stimulus"
import { arrow, autoUpdate, computePosition, flip, offset, shift } from "@floating-ui/dom"

// Positions hover tooltips and click-triggered dropdowns/popovers with Floating UI.
let openDismissibleTooltip = null

export default class extends Controller {
  static targets = ["trigger", "content", "arrow"]
  static values = {
    dismissible: { type: Boolean, default: false },
    placement: { type: String, default: "top" }
  }

  connect() {
    this._handleDocumentClick = this._handleDocumentClick.bind(this)
    this._handleEscape = this._handleEscape.bind(this)
    this._handleMenuKeydown = this._handleMenuKeydown.bind(this)
  }

  disconnect() {
    this._close({ restoreFocus: false })
  }

  show() {
    if (this._ignoreFocus) return
    this._show()
  }

  hide(event) {
    if (event?.key === "Escape") event.preventDefault()
    this._close()
  }

  preview() {
    if (this._ignoreFocus) return
    this.cancelHidePreview()
    if (this._pinned) return

    this._previewing = true
    this._show()
  }

  hidePreview(event) {
    if (!this._previewing || this._pinned) return
    if (this._movingWithinTooltip(event)) return

    this._schedulePreviewHide()
  }

  cancelHidePreview() {
    if (this._previewHideTimeout) {
      clearTimeout(this._previewHideTimeout)
      this._previewHideTimeout = null
    }
  }

  toggle() {
    this.cancelHidePreview()

    if (this._pinned) {
      this.hide()
    } else {
      this._previewing = false
      this._pinned = true
      this._show()
    }
  }

  openMenu(event) {
    event.preventDefault()
    if (this._pinned) {
      this._moveFocusIntoContent()
    } else {
      this.toggle()
    }
  }

  _show() {
    if (this.dismissibleValue) {
      this._closeOpenDismissibleTooltip()
      openDismissibleTooltip = this
    }

    const request = this._newShowRequest()
    this._position().then((trigger) => {
      if (!trigger || !this._isCurrentShowRequest(request)) return

      this._showContent()
      this._startAutoUpdate(trigger)
      this._addDismissListeners()
    })
  }

  _close({ restoreFocus = true } = {}) {
    const trigger = this._restoreFocusTo
    const shouldRestore =
      restoreFocus && this._pinned && trigger && this.element.contains(document.activeElement)
    this._restoreFocusTo = null
    this._newShowRequest()
    this.cancelHidePreview()
    this._previewing = false
    this._pinned = false
    this._hideContent()
    this._stopAutoUpdate()
    this._removeDismissListeners()
    if (shouldRestore) {
      this._ignoreFocus = true
      trigger.focus()
      this._ignoreFocus = false
    }
  }

  _showContent() {
    if (!this.hasContentTarget) return

    this.contentTarget.classList.add("is-visible")
    this._syncExpandedState(true)
    if (this._pinned) this._moveFocusIntoContent()
  }

  _moveFocusIntoContent() {
    const role = this.contentTarget.getAttribute("role")
    if (role !== "dialog" && role !== "menu") return

    this._restoreFocusTo = this._triggerTarget()
    const focusable =
      role === "menu"
        ? this._menuItems()[0]
        : this.contentTarget.querySelector(
            "a[href], button:not([disabled]), input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex='-1'])"
          )
    if (focusable) {
      focusable.focus()
      return
    }

    this.contentTarget.setAttribute("tabindex", "-1")
    this.contentTarget.focus()
  }

  _menuItems() {
    if (!this.hasContentTarget) return []

    return [...this.contentTarget.querySelectorAll('[role="menuitem"]')]
  }

  _hideContent() {
    if (!this.hasContentTarget) return

    this.contentTarget.classList.remove("is-visible")
    this._syncExpandedState(false)
  }

  _isHidden() {
    return !this.hasContentTarget || !this.contentTarget.classList.contains("is-visible")
  }

  _closeOpenDismissibleTooltip() {
    if (openDismissibleTooltip && openDismissibleTooltip !== this) {
      openDismissibleTooltip.hide()
    }
  }

  _schedulePreviewHide() {
    this.cancelHidePreview()

    this._previewHideTimeout = setTimeout(() => {
      if (!this._previewing || this._pinned) return

      this.hide()
    }, 150)
  }

  _movingWithinTooltip(event) {
    return event?.relatedTarget instanceof Node && this.element.contains(event.relatedTarget)
  }

  _addDismissListeners() {
    if (!this.dismissibleValue) {
      document.addEventListener("keydown", this._handleEscape)
      return
    }

    if (this.hasContentTarget && this.contentTarget.getAttribute("role") === "menu") {
      this.contentTarget.addEventListener("keydown", this._handleMenuKeydown)
    }

    requestAnimationFrame(() => {
      if (openDismissibleTooltip !== this || this._isHidden()) return

      document.addEventListener("click", this._handleDocumentClick)
      document.addEventListener("keydown", this._handleEscape)
    })
  }

  _removeDismissListeners() {
    if (openDismissibleTooltip === this) openDismissibleTooltip = null

    if (this.hasContentTarget) {
      this.contentTarget.removeEventListener("keydown", this._handleMenuKeydown)
    }
    document.removeEventListener("click", this._handleDocumentClick)
    document.removeEventListener("keydown", this._handleEscape)
  }

  _handleDocumentClick(event) {
    if (!this.element.contains(event.target)) this.hide()
  }

  _handleEscape(event) {
    if (event.key === "Escape") this.hide(event)
  }

  _handleMenuKeydown(event) {
    const items = this._menuItems()
    if (!items.length) return

    const currentIndex = items.indexOf(document.activeElement)
    if (event.key === "ArrowDown") {
      event.preventDefault()
      items[(currentIndex + 1) % items.length].focus()
    } else if (event.key === "ArrowUp") {
      event.preventDefault()
      items[(currentIndex - 1 + items.length) % items.length].focus()
    } else if (event.key === "Home") {
      event.preventDefault()
      items[0].focus()
    } else if (event.key === "End") {
      event.preventDefault()
      items[items.length - 1].focus()
    } else if (event.key === " ") {
      event.preventDefault()
      const current = items[currentIndex]
      if (current && current.getAttribute("aria-disabled") !== "true") current.click()
    } else if (event.key === "Tab") {
      this._close({ restoreFocus: false })
    }
  }

  _startAutoUpdate(trigger) {
    if (!this.hasContentTarget) return

    this._stopAutoUpdate()
    this._cleanupAutoUpdate = autoUpdate(trigger, this.contentTarget, () => {
      this._position()
    })
  }

  _stopAutoUpdate() {
    if (this._cleanupAutoUpdate) {
      this._cleanupAutoUpdate()
      this._cleanupAutoUpdate = null
    }
  }

  _newShowRequest() {
    this._showRequest = (this._showRequest || 0) + 1
    return this._showRequest
  }

  _isCurrentShowRequest(request) {
    return (
      this._showRequest === request && (!this.dismissibleValue || openDismissibleTooltip === this)
    )
  }

  async _position() {
    const trigger = this._triggerTarget()
    if (!trigger || !this.hasContentTarget) return null

    const content = this.contentTarget
    const arrowEl = this.hasArrowTarget ? this.arrowTarget : null

    Object.assign(content.style, {
      position: "fixed",
      left: "0px",
      top: "0px"
    })

    const middleware = [offset(8), flip(), shift({ padding: 3 })]
    if (arrowEl) middleware.push(arrow({ element: arrowEl }))

    const { x, y, placement, middlewareData } = await computePosition(trigger, content, {
      placement: this.placementValue,
      strategy: "fixed",
      middleware
    })

    Object.assign(content.style, {
      left: `${x}px`,
      top: `${y}px`
    })

    if (arrowEl && middlewareData.arrow) {
      this._positionArrow(arrowEl, placement, middlewareData.arrow)
    }

    return trigger
  }

  _positionArrow(arrowEl, placement, { x, y }) {
    const staticSide = {
      top: "bottom",
      right: "left",
      bottom: "top",
      left: "right"
    }[placement.split("-")[0]]

    Object.assign(arrowEl.style, {
      left: x != null ? `${x}px` : "",
      top: y != null ? `${y}px` : "",
      right: "",
      bottom: "",
      [staticSide]: "-4px"
    })
  }

  _syncExpandedState(expanded) {
    if (!this.dismissibleValue || !this.hasTriggerTarget) return

    this.triggerTarget.setAttribute("aria-expanded", expanded)
  }

  _triggerTarget() {
    return this.hasTriggerTarget ? this.triggerTarget : this.element
  }
}
