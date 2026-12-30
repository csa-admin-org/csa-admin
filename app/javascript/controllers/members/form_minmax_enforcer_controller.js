import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static get targets() {
    return ["input"]
  }

  enforce(event) {
    let input = event.target
    let previousValue = input.value
    let value = parseInt(input.value, 10)

    let minValue = parseInt(input.getAttribute("min"), 10) || 0
    let maxValue = parseInt(input.getAttribute("max"), 10) || Infinity
    let step = parseInt(input.getAttribute("step"), 10) || 1

    if (Number.isNaN(value)) {
      if (minValue > 0) input.value = minValue
    } else if (value < minValue) {
      input.value = minValue
    } else if (value > maxValue) {
      input.value = maxValue
    } else {
      input.value = Math.round((value - minValue) / step) * step + minValue
    }

    if (input.value !== previousValue) {
      input.dispatchEvent(new Event("input", { bubbles: true }))
    }
  }
}
