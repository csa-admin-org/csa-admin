import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["panel", "button", "expandIcon", "collapseIcon", "weekButton", "weekdays"]

  toggle() {
    const next = !this._allExpanded()
    this.panelTargets.forEach((panel) => panel.classList.toggle("is-hidden", !next))
    this._sync()
  }

  toggleWeek(event) {
    const panelId = event.currentTarget.getAttribute("aria-controls")
    const panel = this.panelTargets.find((target) => target.id === panelId)
    if (!panel) return

    panel.classList.toggle("is-hidden")
    this._sync()
  }

  _allExpanded() {
    return (
      this.panelTargets.length > 0 && this.panelTargets.every((panel) => this._isExpanded(panel))
    )
  }

  _isExpanded(panel) {
    return !panel.classList.contains("is-hidden")
  }

  _sync() {
    const allExpanded = this._allExpanded()
    this.buttonTarget.setAttribute("aria-expanded", String(allExpanded))
    this.expandIconTarget.classList.toggle("is-hidden", allExpanded)
    this.collapseIconTarget.classList.toggle("is-hidden", !allExpanded)

    this.weekButtonTargets.forEach((button) => {
      const panelId = button.getAttribute("aria-controls")
      const panel = this.panelTargets.find((target) => target.id === panelId)
      button.setAttribute("aria-expanded", String(Boolean(panel && this._isExpanded(panel))))
    })

    if (this.hasWeekdaysTarget) {
      const panelId = this.weekdaysTarget.dataset.calendarDetailsFor
      const panel = this.panelTargets.find((target) => target.id === panelId)
      this.weekdaysTarget.classList.toggle("is-hidden", !(panel && this._isExpanded(panel)))
    }
  }
}
