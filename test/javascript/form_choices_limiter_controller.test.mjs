import assert from "node:assert/strict"
import { registerHooks } from "node:module"
import { test } from "node:test"
import { pathToFileURL } from "node:url"
import path from "node:path"

const utilsUrl = pathToFileURL(
  path.resolve(import.meta.dirname, "../../app/javascript/components/utils.js")
).href

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === "@hotwired/stimulus") {
      return {
        shortCircuit: true,
        url: "data:text/javascript,export class Controller {}"
      }
    }
    if (specifier === "components/utils") {
      return {
        shortCircuit: true,
        url: utilsUrl
      }
    }
    return nextResolve(specifier, context)
  }
})

const { default: FormChoicesLimiterController } =
  await import("../../app/javascript/controllers/members/form_choices_limiter_controller.js")

function makeWindow() {
  const listeners = new Map()
  return {
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, new Set())
      listeners.get(type).add(fn)
    },
    removeEventListener(type, fn) {
      listeners.get(type)?.delete(fn)
    },
    dispatchEvent(type, event = {}) {
      for (const fn of listeners.get(type) ?? []) fn(event)
    },
    listenerCount(type) {
      return listeners.get(type)?.size ?? 0
    }
  }
}

function makeLabel(forId) {
  const classes = new Set()
  return {
    forId,
    classList: {
      add(name) {
        classes.add(name)
      },
      remove(name) {
        classes.delete(name)
      },
      contains(name) {
        return classes.has(name)
      }
    }
  }
}

function makeRadio({ id, value, checked = false, disabled = false }) {
  let changeEvents = 0
  return {
    tagName: "INPUT",
    id,
    value: String(value),
    checked,
    disabled,
    setAttribute(name) {
      if (name === "disabled") this.disabled = true
    },
    removeAttribute(name) {
      if (name === "disabled") this.disabled = false
    },
    dispatchEvent(event) {
      if (event.type === "change") changeEvents += 1
    },
    get changeEvents() {
      return changeEvents
    }
  }
}

function makeSelect(optionSpecs, { disabled = false } = {}) {
  let changeEvents = 0
  const options = optionSpecs.map(({ value, selected = false, disabled: optDisabled = false }) => {
    const option = {
      value: String(value),
      _selected: selected,
      disabled: optDisabled,
      get selected() {
        return this._selected
      },
      set selected(val) {
        if (val) {
          for (const other of options) other._selected = false
        }
        this._selected = Boolean(val)
      }
    }
    return option
  })
  return {
    tagName: "SELECT",
    disabled,
    options,
    get value() {
      const selected = options.find((o) => o.selected)
      return selected ? selected.value : ""
    },
    dispatchEvent(event) {
      if (event.type === "change") changeEvents += 1
    },
    get changeEvents() {
      return changeEvents
    }
  }
}

function makeDepot({ value, valuesParam, checked = false, disabled = false }) {
  return {
    value: String(value),
    checked,
    disabled,
    dataset: {
      formChoicesLimiterValuesParam: valuesParam
    }
  }
}

function setupController({ depots = [], inputs = [], labels = [] }) {
  const mockWindow = makeWindow()
  globalThis.window = mockWindow
  globalThis.document = {
    querySelectorAll(selector) {
      const match = /^label\[for='(.+)'\]$/.exec(selector)
      if (!match) return []
      return labels.filter((l) => l.forId === match[1])
    }
  }

  const controller = new FormChoicesLimiterController()
  controller.element = {
    querySelector(selector) {
      if (selector === "[data-form-choices-limiter-values-param]:checked:not(:disabled)") {
        return depots.find((d) => d.checked && !d.disabled) ?? null
      }
      return null
    }
  }
  controller.inputTargets = inputs
  controller.hasInputTarget = inputs.length > 0

  return { controller, mockWindow }
}

test("connect filters select options when a depot is already checked", () => {
  const depotA = makeDepot({ value: 1, valuesParam: "10,12", checked: true })
  const depotB = makeDepot({ value: 2, valuesParam: "11,13" })
  const select = makeSelect([
    { value: "" },
    { value: "10" },
    { value: "11", selected: true },
    { value: "12" },
    { value: "13" }
  ])

  const { controller, mockWindow } = setupController({
    depots: [depotA, depotB],
    inputs: [select]
  })
  controller.connect()

  assert.deepEqual(
    select.options.map((o) => [o.value, o.disabled, o.selected]),
    [
      ["", false, false],
      ["10", false, true],
      ["11", true, false],
      ["12", false, false],
      ["13", true, false]
    ]
  )
  assert.equal(select.changeEvents, 1)

  controller.disconnect()
  assert.equal(mockWindow.listenerCount("pageshow"), 0)
})

test("connect preserves an already-selected valid cycle without dispatching redundant change", () => {
  const depotA = makeDepot({ value: 1, valuesParam: "10,12", checked: true })
  const select = makeSelect([
    { value: "" },
    { value: "10" },
    { value: "11" },
    { value: "12", selected: true }
  ])

  const { controller } = setupController({ depots: [depotA], inputs: [select] })
  controller.connect()

  assert.equal(select.value, "12")
  assert.equal(select.options[1].disabled, false)
  assert.equal(select.options[2].disabled, true)
  assert.equal(select.options[3].disabled, false)
  assert.equal(select.changeEvents, 0)
  controller.disconnect()
})

test("connect does not re-enable disabled select options when no depot is checked", () => {
  const depotA = makeDepot({ value: 1, valuesParam: "10,12", checked: false })
  const select = makeSelect([
    { value: "", selected: true },
    { value: "10", disabled: false },
    { value: "11", disabled: true }
  ])

  const { controller } = setupController({ depots: [depotA], inputs: [select] })
  controller.connect()

  assert.equal(select.value, "")
  assert.equal(select.options[1].disabled, false)
  assert.equal(select.options[2].disabled, true)
  assert.equal(select.changeEvents, 0)
  controller.disconnect()
})

test("connect ignores a checked depot when it is disabled (support member mode)", () => {
  const depotA = makeDepot({ value: 1, valuesParam: "10", checked: true, disabled: true })
  const radio10 = makeRadio({ id: "cycle_10", value: 10, disabled: true })
  const radio11 = makeRadio({ id: "cycle_11", value: 11, disabled: true })
  const label10 = makeLabel("cycle_10")
  const label11 = makeLabel("cycle_11")

  const { controller } = setupController({
    depots: [depotA],
    inputs: [radio10, radio11],
    labels: [label10, label11]
  })
  controller.connect()

  assert.equal(radio10.disabled, true)
  assert.equal(radio11.disabled, true)
  assert.equal(label10.classList.contains("disabled"), true)
  assert.equal(label11.classList.contains("disabled"), true)
  controller.disconnect()
})

test("connect filters radio choices when a depot is already checked", () => {
  const depotA = makeDepot({ value: 1, valuesParam: "10,12", checked: true })
  const radio10 = makeRadio({ id: "cycle_10", value: 10 })
  const radio11 = makeRadio({ id: "cycle_11", value: 11, checked: true })
  const radio12 = makeRadio({ id: "cycle_12", value: 12 })
  const labels = [makeLabel("cycle_10"), makeLabel("cycle_11"), makeLabel("cycle_12")]

  const { controller } = setupController({
    depots: [depotA],
    inputs: [radio10, radio11, radio12],
    labels
  })
  controller.connect()

  assert.equal(radio10.disabled, false)
  assert.equal(radio10.checked, true)
  assert.equal(radio10.changeEvents, 1)
  assert.equal(radio11.disabled, true)
  assert.equal(radio11.checked, false)
  assert.equal(labels[1].classList.contains("disabled"), true)
  assert.equal(radio12.disabled, false)
  assert.equal(radio12.checked, false)
  controller.disconnect()
})

test("connect keeps an already-checked valid radio choice", () => {
  const depotA = makeDepot({ value: 1, valuesParam: "10,12", checked: true })
  const radio10 = makeRadio({ id: "cycle_10", value: 10 })
  const radio11 = makeRadio({ id: "cycle_11", value: 11 })
  const radio12 = makeRadio({ id: "cycle_12", value: 12, checked: true })
  const labels = [makeLabel("cycle_10"), makeLabel("cycle_11"), makeLabel("cycle_12")]

  const { controller } = setupController({
    depots: [depotA],
    inputs: [radio10, radio11, radio12],
    labels
  })
  controller.connect()

  assert.equal(radio10.checked, false)
  assert.equal(radio12.checked, true)
  assert.equal(radio11.disabled, true)
  assert.equal(radio10.changeEvents, 0)
  assert.equal(radio12.changeEvents, 0)
  controller.disconnect()
})

test("pageshow re-applies checked depot filter when browser restores form state after connect", () => {
  const depotA = makeDepot({ value: 1, valuesParam: "10,12", checked: false })
  const select = makeSelect([
    { value: "", selected: true },
    { value: "10" },
    { value: "11" },
    { value: "12" }
  ])

  const { controller, mockWindow } = setupController({ depots: [depotA], inputs: [select] })
  controller.connect()

  // Simulate browser restoring form state after connect (or from bfcache)
  depotA.checked = true
  select.options[2].selected = true // restored invalid cycle 11

  mockWindow.dispatchEvent("pageshow", { persisted: true })

  assert.equal(select.options[1].disabled, false)
  assert.equal(select.options[2].disabled, true)
  assert.equal(select.options[3].disabled, false)
  assert.equal(select.value, "10")
  assert.equal(select.changeEvents, 1)
  controller.disconnect()
})

test("limitChoices without event params re-applies checked depot filter after basket size change", () => {
  const depotA = makeDepot({ value: 1, valuesParam: "10", checked: true })
  const radio10 = makeRadio({ id: "cycle_10", value: 10, checked: true })
  const radio11 = makeRadio({ id: "cycle_11", value: 11 })
  const labels = [makeLabel("cycle_10"), makeLabel("cycle_11")]

  const { controller } = setupController({
    depots: [depotA],
    inputs: [radio10, radio11],
    labels
  })
  controller.connect()

  // Simulate form-disabler#enableInputs re-enabling every input on basket size switch
  radio11.disabled = false
  labels[1].classList.remove("disabled")

  controller.limitChoices({ params: {} })

  assert.equal(radio10.disabled, false)
  assert.equal(radio10.checked, true)
  assert.equal(radio11.disabled, true)
  assert.equal(labels[1].classList.contains("disabled"), true)
  controller.disconnect()
})
