import { Controller } from "@hotwired/stimulus"
import { checked, prop, addClass, removeClass } from "components/utils"

export default class extends Controller {
  static get targets() {
    return ["input"]
  }

  connect() {
    this.#onPageShow = () => this.#syncFromChecked()
    window.addEventListener("pageshow", this.#onPageShow)
    this.#syncFromChecked()
  }

  disconnect() {
    window.removeEventListener("pageshow", this.#onPageShow)
  }

  limitChoices(event) {
    if (!this.hasInputTarget) return

    const values =
      event.params.values != null ? this.#parseValues(event.params.values) : this.#checkedValues()
    if (values === null) return

    this.#applyValues(values, { alwaysDispatchChange: true })
  }

  #onPageShow = null

  #syncFromChecked() {
    if (!this.hasInputTarget) return

    const values = this.#checkedValues()
    if (values !== null) {
      this.#applyValues(values, { alwaysDispatchChange: false })
    } else {
      for (const input of this.inputTargets) {
        if (input.tagName !== "SELECT" && input.disabled) {
          addClass(`label[for='${input.id}']`, "disabled")
        }
      }
    }
  }

  #checkedValues() {
    const trigger = this.element.querySelector(
      "[data-form-choices-limiter-values-param]:checked:not(:disabled)"
    )
    const raw = trigger?.dataset.formChoicesLimiterValuesParam
    return raw == null ? null : this.#parseValues(raw)
  }

  #parseValues(raw) {
    return raw
      .toString()
      .split(",")
      .filter((v) => v.length > 0)
  }

  #applyValues(values, { alwaysDispatchChange }) {
    for (const input of this.inputTargets) {
      if (input.tagName === "SELECT") {
        this.#limitSelectOptions(input, values, { alwaysDispatchChange })
      } else {
        const label = `label[for='${input.id}']`
        if (values.includes(input.value)) {
          removeClass(label, "disabled")
          prop(input, "disabled", false)
        } else {
          addClass(label, "disabled")
          checked(input, false)
          prop(input, "disabled", true)
        }
      }
    }

    const radios = Array.from(this.inputTargets).filter((i) => i.tagName !== "SELECT")
    if (radios.length > 0 && !radios.some((i) => i.checked && !i.disabled)) {
      const firstEnabled = radios.find((i) => !i.disabled)
      if (firstEnabled) {
        checked(firstEnabled, true)
        if (!alwaysDispatchChange) {
          firstEnabled.dispatchEvent(new Event("change", { bubbles: true }))
        }
      }
    }
  }

  #limitSelectOptions(select, values, { alwaysDispatchChange }) {
    const previousValue = select.value
    let hasSelectedValid = false
    for (const option of select.options) {
      if (!option.value) continue // skip blank prompt
      const allowed = values.includes(option.value)
      option.disabled = !allowed
      if (!allowed && option.selected) {
        option.selected = false
      }
      if (allowed && option.selected) {
        hasSelectedValid = true
      }
    }
    if (!hasSelectedValid) {
      const firstEnabled = Array.from(select.options).find((o) => o.value && !o.disabled)
      if (firstEnabled) {
        firstEnabled.selected = true
      } else {
        const blank = Array.from(select.options).find((o) => !o.value)
        if (blank) blank.selected = true
      }
    }
    if (alwaysDispatchChange || select.value !== previousValue) {
      select.dispatchEvent(new Event("change", { bubbles: true }))
    }
  }
}
