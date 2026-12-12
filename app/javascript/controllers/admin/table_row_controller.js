import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { hide, addClass } from "components/utils"

export default class extends Controller {
  static targets = ["row"]

  disconnect() {
    this.cancelPrefetch()
  }

  navigate(event) {
    const row = event.target.closest("tr")
    if (!row) return

    if (event.target.closest("a")) return
    if (event.target.closest("button, form.button_to, [role='button'], .tooltip-trigger")) return
    if (event.target.closest("input, select, textarea, label")) return

    event.preventDefault()
    event.stopPropagation()

    const url = this.getRowURL(row)
    if (url) {
      if (event.metaKey || event.ctrlKey) {
        window.open(url, "_blank")
      } else {
        Turbo.visit(url)
      }
    }
  }

  rowTargetConnected(element) {
    hide(element.querySelector("a[data-table-row='hidden']"))

    if (this.getRowURL(element)) {
      addClass(element, "is-clickable")
    }
  }

  focus(event) {
    const row = event.target.closest("tr")
    if (!row) return

    if (event.target.closest("input, select, textarea, label, button, form.button_to")) return
    if (event.target.closest(".tooltip-trigger, [role='button']")) return

    row.focus({ preventScroll: true })
  }

  handleKeydown(event) {
    const row = event.target.closest("tr")
    if (!row) return

    if (
      event.target.closest(
        "input, select, textarea, label, button, form.button_to, [role='button'], .tooltip-trigger"
      )
    )
      return

    if (event.key === "Enter") {
      this.navigate(event)
    } else if (event.key === "ArrowUp") {
      event.preventDefault()
      const prevRow = this.getPreviousRow(row)
      if (prevRow) prevRow.focus()
    } else if (event.key === "ArrowDown") {
      event.preventDefault()
      const nextRow = this.getNextRow(row)
      if (nextRow) nextRow.focus()
    }
  }

  prefetch(event) {
    const row = event.target.closest("tr")
    if (!row) return

    if (
      event.target.closest(
        "a, button, form.button_to, [role='button'], .tooltip-trigger, input, select, textarea, label"
      )
    ) {
      this.cancelPrefetch()
      return
    }

    const link = this.getRowLink(row)
    if (!link) {
      this.cancelPrefetch()
      return
    }

    if (this.prefetchedLink === link) return

    this.cancelPrefetch()
    this.prefetchedLink = link
    link.dispatchEvent(new MouseEvent("mouseenter", { bubbles: false }))
  }

  cancelPrefetch() {
    if (!this.prefetchedLink) return

    this.prefetchedLink.dispatchEvent(new MouseEvent("mouseleave", { bubbles: false }))
    this.prefetchedLink = null
  }

  getRowLink(row) {
    return (
      row.querySelector('a[data-table-row-action="show"]') ||
      row.querySelector('a[data-table-row-action="edit"]')
    )
  }

  getRowURL(row) {
    return this.getRowLink(row)?.href || null
  }

  getPreviousRow(currentRow) {
    const currentIndex = this.rowTargets.indexOf(currentRow)
    return currentIndex > 0 ? this.rowTargets[currentIndex - 1] : null
  }

  getNextRow(currentRow) {
    const currentIndex = this.rowTargets.indexOf(currentRow)
    return currentIndex < this.rowTargets.length - 1 ? this.rowTargets[currentIndex + 1] : null
  }
}
