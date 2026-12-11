import { Controller } from "@hotwired/stimulus"

// Opens a collapsed region and hides the button that revealed it.
export default class extends Controller {
  static targets = ["panel"]

  open(event) {
    this.panelTarget.classList.remove("is-hidden")
    event.currentTarget.setAttribute("aria-expanded", "true")
    event.currentTarget.classList.add("is-hidden")
  }
}
