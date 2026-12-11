import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["toggle", "close"]

  show(event) {
    event.preventDefault()
    this.opener = event.currentTarget
    document.body.classList.add("member-menu-open")
    this.opener.setAttribute("aria-expanded", "true")
    this.closeTarget.focus()
  }

  hide(event) {
    event?.preventDefault()
    document.body.classList.remove("member-menu-open")
    if (this.hasToggleTarget) this.toggleTarget.setAttribute("aria-expanded", "false")
    this.opener?.focus()
  }

  hideOnEscape(event) {
    if (!document.body.classList.contains("member-menu-open")) return

    this.hide(event)
  }
}
