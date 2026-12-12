import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  connect() {
    const menu = this.element
    const locale = document.documentElement.lang || undefined
    Array.from(menu.getElementsByTagName("li"))
      .sort((a, b) => a.textContent.trim().localeCompare(b.textContent.trim(), locale))
      .forEach((li) => menu.appendChild(li))
  }
}
