import { Controller } from "@hotwired/stimulus"

const TAB_IDS = {
  ActivityParticipation: "activity_participation",
  Share: "share",
  Other: "items"
}

export default class extends Controller {
  showTab() {
    const tabId = TAB_IDS[this.element.value]
    if (!tabId) return

    const tab = this.element
      .closest("form")
      ?.querySelector(`[role="tab"][aria-controls="${tabId}"]`)
    if (!tab || tab.getAttribute("aria-selected") === "true") return

    tab.click()
  }
}
