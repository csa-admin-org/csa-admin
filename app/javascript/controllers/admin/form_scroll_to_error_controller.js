import { Controller } from "@hotwired/stimulus"

const ERROR_SELECTOR =
  "ul.errors, li.error, .field_with_errors, [role='alert'], #dropped-basket-shifts"

const FOCUSABLE_SELECTOR = [
  ".searchable-select-input:not([disabled])",
  ".codejar-editor[contenteditable]",
  "lexxy-editor [contenteditable='true']",
  "lexxy-editor",
  "input:not([type='hidden']):not([disabled]):not([tabindex='-1'])",
  "select:not([disabled]):not([tabindex='-1'])",
  "textarea:not([disabled]):not([tabindex='-1'])"
].join(", ")

export default class extends Controller {
  connect() {
    this.observers = []
    this.onMorph = this.onMorph.bind(this)
    document.addEventListener("turbo:morph", this.onMorph)
    this.scheduleScroll(this.element)
  }

  disconnect() {
    document.removeEventListener("turbo:morph", this.onMorph)
    clearTimeout(this.scrollTimeout)
    this.disconnectObservers()
  }

  onMorph() {
    if (!this.element.isConnected) return
    this.scheduleScroll(this.element, 50)
  }

  scheduleScroll(root, delay = 100) {
    if (!this.findError(root)) return
    clearTimeout(this.scrollTimeout)
    this.scrollTimeout = setTimeout(() => this.scrollAndFocus(root), delay)
  }

  observeForms(event) {
    this.disconnectObservers()
    const targetForm = event?.target?.closest?.("form.formtastic")
    const forms = targetForm
      ? [targetForm]
      : Array.from(document.querySelectorAll("form.formtastic"))
    forms.forEach((form) => {
      const observer = new MutationObserver((mutations) => {
        mutations.forEach((mutation) => {
          if (mutation.type === "attributes" && mutation.attributeName === "aria-busy") {
            if (!form.hasAttribute("aria-busy")) {
              this.observeFormChanges(form)
              observer.disconnect()
            }
          }
        })
      })

      observer.observe(form, { attributes: true })
      this.observers.push(observer)
    })
  }

  observeFormChanges(form) {
    if (this.findError(form)) {
      this.scheduleScroll(form, 50)
      return
    }

    const observer = new MutationObserver((mutations) => {
      const hasAddedNodes = mutations.some(
        (mutation) => mutation.type === "childList" && mutation.addedNodes.length > 0
      )
      if (hasAddedNodes && this.findError(form)) {
        this.scheduleScroll(form, 50)
        observer.disconnect()
      }
    })
    observer.observe(form, { childList: true, subtree: true })
    this.observers.push(observer)
  }

  findError(root) {
    return root.querySelector(ERROR_SELECTOR)
  }

  scrollAndFocus(root) {
    const error = this.findError(root)
    if (!error) return false

    this.revealTab(error)
    error.scrollIntoView({ behavior: "smooth", block: this.scrollBlock(error) })
    this.focusError(error)
    return true
  }

  revealTab(error) {
    const panel = error.closest("[role='tabpanel']")
    if (!panel?.id) return

    const tabsElement = panel.closest("[data-controller~='tabs']")
    if (!tabsElement) return

    const tabsController = this.application.getControllerForElementAndIdentifier(
      tabsElement,
      "tabs"
    )
    if (tabsController) {
      tabsController.showTab(panel.id)
    } else {
      const tab = tabsElement.querySelector(`[role='tab'][aria-controls='${CSS.escape(panel.id)}']`)
      tab?.click()
    }
  }

  focusError(error) {
    if (error.matches("ul.errors, [role='alert']") && error.id !== "dropped-basket-shifts") {
      if (!error.hasAttribute("tabindex")) error.setAttribute("tabindex", "-1")
      error.focus({ preventScroll: true })
      return
    }

    const target = this.findFocusableControl(error)
    if (!target) return

    if (target.classList.contains("searchable-select-input")) {
      target.dataset.skipOpenOnFocus = "true"
    }
    target.focus({ preventScroll: true })
  }

  findFocusableControl(container) {
    const candidates = container.querySelectorAll(FOCUSABLE_SELECTOR)
    return Array.from(candidates).find((el) => this.isVisibleFocusable(el))
  }

  isVisibleFocusable(el) {
    if (el.getAttribute("aria-hidden") === "true") return false
    if (el.closest("[hidden], .is-hidden")) return false
    const style = getComputedStyle(el)
    return style.display !== "none" && style.visibility !== "hidden"
  }

  scrollBlock(error) {
    return error.id === "dropped-basket-shifts" || error.matches("ul.errors, [role='alert']")
      ? "start"
      : "center"
  }

  disconnectObservers() {
    this.observers?.forEach((observer) => observer.disconnect())
    this.observers = []
  }
}
