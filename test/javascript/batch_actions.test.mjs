import assert from "node:assert/strict"
import { test } from "node:test"
import {
  batchActionClick,
  batchActionConfirm,
  batchActionConfirmComplete,
  setBatchActionsAvailable,
  syncBatchActionAvailability,
  tableRowClick,
  toggleAllChange
} from "../../app/javascript/admin/batch_actions.js"

function makeElement({ id = "", attrs = {}, dataset = {}, checked = false, row = null } = {}) {
  const attributes = new Map(Object.entries(attrs))
  const classes = new Set()
  return {
    id,
    dataset,
    checked,
    indeterminate: false,
    hidden: false,
    value: "",
    clicks: 0,
    submitted: 0,
    classList: {
      toggle(name, force) {
        if (force) classes.add(name)
        else classes.delete(name)
      },
      contains(name) {
        return classes.has(name)
      }
    },
    getAttribute(name) {
      return attributes.has(name) ? attributes.get(name) : null
    },
    setAttribute(name, value) {
      attributes.set(name, String(value))
    },
    removeAttribute(name) {
      attributes.delete(name)
    },
    closest(selector) {
      if (selector === "tr") return row
      return null
    },
    click() {
      this.clicks += 1
    },
    submit() {
      this.submitted += 1
    }
  }
}

function makeEvent(detail = []) {
  return {
    detail,
    defaultPrevented: false,
    immediateStopped: false,
    preventDefault() {
      this.defaultPrevented = true
    },
    stopImmediatePropagation() {
      this.immediateStopped = true
    }
  }
}

function makeDoc({ boxes = [], items = [], toggleAll = null, hint = null } = {}) {
  const batchAction = makeElement({ id: "batch_action" })
  const form = makeElement({ id: "collection_selection" })
  return {
    batchAction,
    form,
    getElementById(id) {
      if (id === "batch_action") return batchAction
      if (id === "collection_selection") return form
      return null
    },
    querySelector(selector) {
      if (selector === "[data-batch-actions-hint]") return hint
      if (selector === ".batch-actions-toggle-all") return toggleAll
      return null
    },
    querySelectorAll(selector) {
      if (selector === "[data-batch-action-item]") return items
      if (selector === ".batch-actions-resource-selection") return boxes
      if (selector === ".batch-actions-resource-selection:checked") {
        return boxes.filter((box) => box.checked)
      }
      return []
    }
  }
}

test("disabled batch action blocks click and UJS confirm", () => {
  const item = makeElement({
    attrs: { "aria-disabled": "true" },
    dataset: { action: "destroy", confirm: "Delete?" }
  })
  const doc = makeDoc({ items: [item] })

  const clickEvent = makeEvent()
  batchActionClick.call(item, clickEvent, doc)
  assert.equal(clickEvent.defaultPrevented, true)
  assert.equal(clickEvent.immediateStopped, true)
  assert.equal(doc.batchAction.value, "")
  assert.equal(doc.form.submitted, 0)

  const confirmEvent = makeEvent()
  batchActionConfirm.call(item, confirmEvent)
  assert.equal(confirmEvent.defaultPrevented, true)
  assert.equal(confirmEvent.immediateStopped, true)
})

test("enabled batch action submits or waits for confirm:complete", () => {
  const direct = makeElement({ dataset: { action: "open_shop" } })
  const confirmed = makeElement({ dataset: { action: "destroy", confirm: "Delete?" } })
  const doc = makeDoc({ items: [direct, confirmed] })

  batchActionClick.call(direct, makeEvent(), doc)
  assert.equal(doc.batchAction.value, "open_shop")
  assert.equal(doc.form.submitted, 1)

  const confirmEvent = makeEvent()
  batchActionConfirm.call(confirmed, confirmEvent)
  assert.equal(confirmEvent.defaultPrevented, false)

  batchActionClick.call(confirmed, makeEvent(), doc)
  assert.equal(doc.batchAction.value, "destroy")
  assert.equal(doc.form.submitted, 1)

  batchActionConfirmComplete.call(confirmed, makeEvent([false]), doc)
  assert.equal(doc.form.submitted, 1)

  batchActionConfirmComplete.call(confirmed, makeEvent([true]), doc)
  assert.equal(doc.form.submitted, 2)
})

test("availability sync toggles hint, aria-disabled, aria-describedby, and toggle-all", () => {
  const hint = makeElement({ id: "batch-actions-disabled-hint" })
  const item = makeElement({ attrs: { "aria-disabled": "true" } })
  const toggleAll = makeElement()
  const box1 = makeElement({ checked: false })
  const box2 = makeElement({ checked: false })
  const doc = makeDoc({ boxes: [box1, box2], items: [item], toggleAll, hint })

  syncBatchActionAvailability(doc)
  assert.equal(hint.hidden, false)
  assert.equal(item.getAttribute("aria-disabled"), "true")
  assert.equal(item.getAttribute("aria-describedby"), "batch-actions-disabled-hint")
  assert.equal(toggleAll.checked, false)
  assert.equal(toggleAll.indeterminate, false)

  box1.checked = true
  syncBatchActionAvailability(doc)
  assert.equal(hint.hidden, true)
  assert.equal(item.getAttribute("aria-disabled"), null)
  assert.equal(item.getAttribute("aria-describedby"), null)
  assert.equal(toggleAll.checked, false)
  assert.equal(toggleAll.indeterminate, true)

  box2.checked = true
  syncBatchActionAvailability(doc)
  assert.equal(toggleAll.checked, true)
  assert.equal(toggleAll.indeterminate, false)

  setBatchActionsAvailable(false, doc)
  assert.equal(hint.hidden, false)
  assert.equal(item.getAttribute("aria-disabled"), "true")
})

test("selecting a row with data-batch-actions-disabled disables only those actions", () => {
  const hint = makeElement({ id: "batch-actions-disabled-hint" })
  const destroyItem = makeElement({
    attrs: { "aria-disabled": "true" },
    dataset: { action: "destroy" }
  })
  const openShopItem = makeElement({
    attrs: { "aria-disabled": "true" },
    dataset: { action: "open_shop" }
  })
  const destroyableBox = makeElement({ checked: true })
  const blockedBox = makeElement({
    checked: false,
    dataset: { batchActionsDisabled: "destroy" }
  })
  const doc = makeDoc({
    boxes: [destroyableBox, blockedBox],
    items: [destroyItem, openShopItem],
    hint
  })

  syncBatchActionAvailability(doc)
  assert.equal(hint.hidden, true)
  assert.equal(destroyItem.getAttribute("aria-disabled"), null)
  assert.equal(openShopItem.getAttribute("aria-disabled"), null)

  blockedBox.checked = true
  syncBatchActionAvailability(doc)
  assert.equal(hint.hidden, true)
  assert.equal(destroyItem.getAttribute("aria-disabled"), "true")
  assert.equal(destroyItem.getAttribute("aria-describedby"), null)
  assert.equal(openShopItem.getAttribute("aria-disabled"), null)

  blockedBox.checked = false
  syncBatchActionAvailability(doc)
  assert.equal(destroyItem.getAttribute("aria-disabled"), null)
  assert.equal(openShopItem.getAttribute("aria-disabled"), null)
})

test("toggle-all with zero selectable rows leaves batch actions disabled", () => {
  const hint = makeElement({ id: "batch-actions-disabled-hint" })
  const item = makeElement({ attrs: { "aria-disabled": "true" } })
  const toggleAll = makeElement({ checked: true })
  const doc = makeDoc({ boxes: [], items: [item], toggleAll, hint })

  toggleAllChange.call(toggleAll, makeEvent(), doc)
  assert.equal(item.getAttribute("aria-disabled"), "true")
  assert.equal(hint.hidden, false)
  assert.equal(toggleAll.checked, false)
})

test("toggle-all marks only selectable rows as selected", () => {
  const selectableRow = makeElement()
  const nonSelectableRow = makeElement()
  const box = makeElement({ row: selectableRow })
  const item = makeElement({ attrs: { "aria-disabled": "true" } })
  const toggleAll = makeElement({ checked: true })
  const doc = makeDoc({ boxes: [box], items: [item], toggleAll })

  toggleAllChange.call(toggleAll, makeEvent(), doc)
  assert.equal(box.checked, true)
  assert.equal(selectableRow.classList.contains("selected"), true)
  assert.equal(nonSelectableRow.classList.contains("selected"), false)
  assert.equal(item.getAttribute("aria-disabled"), null)
})

test("tableRowClick ignores labels and tooltip triggers but clicks checkbox on plain cells", () => {
  const checkbox = makeElement()
  const row = { querySelector: () => checkbox }

  const labelClickTarget = {
    closest(selector) {
      if (selector.includes("label")) return {}
      if (selector === "tr") return row
      return null
    }
  }
  tableRowClick({ target: labelClickTarget })
  assert.equal(checkbox.clicks, 0)

  const tooltipClickTarget = {
    closest(selector) {
      if (selector.includes(".tooltip-trigger")) return {}
      if (selector === "tr") return row
      return null
    }
  }
  tableRowClick({ target: tooltipClickTarget })
  assert.equal(checkbox.clicks, 0)

  const cellClickTarget = {
    closest(selector) {
      if (selector === "tr") return row
      return null
    }
  }
  tableRowClick({ target: cellClickTarget })
  assert.equal(checkbox.clicks, 1)
})
