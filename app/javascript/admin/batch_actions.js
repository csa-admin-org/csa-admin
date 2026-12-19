// ActiveAdmin's batch_actions.js disables the whole toggle until a row is
// checked, so the menu cannot explain itself. This copy keeps the toggle
// openable and disables each action until a selection exists.

const HINT_ID = "batch-actions-disabled-hint"

const delegate = function (doc, selector, eventName, handler) {
  doc.addEventListener(eventName, (event) => {
    const target = event.target?.closest?.(selector)
    if (target) handler.call(target, event, doc)
  })
}

const submitForm = function (doc) {
  const form = doc.getElementById("collection_selection")
  if (form) form.submit()
}

export const batchActionClick = function (event, doc = document) {
  event.preventDefault()

  if (this.getAttribute("aria-disabled") === "true") {
    event.stopImmediatePropagation()
    return
  }

  const batchAction = doc.getElementById("batch_action")
  if (batchAction) batchAction.value = this.dataset.action

  if (!this.dataset.confirm && !this.dataset.modalTarget) submitForm(doc)
}

export const batchActionConfirm = function (event) {
  if (this.getAttribute("aria-disabled") === "true") {
    event.preventDefault()
    event.stopImmediatePropagation()
  }
}

export const batchActionConfirmComplete = function (event, doc = document) {
  event.preventDefault()
  if (this.getAttribute("aria-disabled") === "true") return
  if (event.detail?.[0] !== true) return

  const batchAction = doc.getElementById("batch_action")
  if (batchAction) batchAction.value = this.dataset.action
  submitForm(doc)
}

export const batchActionFormSubmit = function (event, doc = document) {
  event.preventDefault()
  const json = JSON.stringify(Object.fromEntries(new FormData(this).entries()))
  const inputsField = doc.getElementById("batch_action_inputs")
  const form = doc.getElementById("collection_selection")
  if (json && inputsField && form) {
    inputsField.value = json
    form.submit()
  }
}

const disabledActionsFor = function (checkedBoxes) {
  const disabled = new Set()
  for (const box of checkedBoxes) {
    const actions = box.dataset?.batchActionsDisabled
    if (!actions) continue
    for (const action of actions.split(/\s+/)) {
      if (action) disabled.add(action)
    }
  }
  return disabled
}

export const setBatchActionsAvailable = function (
  available,
  doc = document,
  disabledActions = new Set()
) {
  const hint = doc.querySelector("[data-batch-actions-hint]")
  if (hint) hint.hidden = available

  for (const item of doc.querySelectorAll("[data-batch-action-item]")) {
    const blocked = !available || disabledActions.has(item.dataset?.action)
    if (blocked) {
      item.setAttribute("aria-disabled", "true")
      if (!available && hint) {
        item.setAttribute("aria-describedby", hint.id || HINT_ID)
      } else {
        item.removeAttribute("aria-describedby")
      }
    } else {
      item.removeAttribute("aria-disabled")
      item.removeAttribute("aria-describedby")
    }
  }
}

export const syncBatchActionAvailability = function (doc = document) {
  const boxes = doc.querySelectorAll(".batch-actions-resource-selection")
  const checkedBoxes = doc.querySelectorAll(".batch-actions-resource-selection:checked")
  const numChecked = checkedBoxes.length
  const allChecked = boxes.length > 0 && numChecked === boxes.length
  const someChecked = numChecked > 0 && numChecked < boxes.length

  const toggleAll = doc.querySelector(".batch-actions-toggle-all")
  if (toggleAll) {
    toggleAll.checked = allChecked
    toggleAll.indeterminate = someChecked
  }

  setBatchActionsAvailable(numChecked > 0, doc, disabledActionsFor(checkedBoxes))
}

export const toggleAllChange = function (_event, doc = document) {
  const checkboxes = doc.querySelectorAll(".batch-actions-resource-selection")
  for (const checkbox of checkboxes) {
    checkbox.checked = this.checked
    checkbox.closest("tr")?.classList.toggle("selected", this.checked)
  }

  syncBatchActionAvailability(doc)
}

export const toggleCheckboxChange = function (_event, doc = document) {
  this.closest("tr")?.classList.toggle("selected", this.checked)
  syncBatchActionAvailability(doc)
}

export const tableRowClick = function (event) {
  if (event.target?.closest?.("a, button, label, input, select, textarea, .tooltip-trigger")) return

  const checkbox = event.target?.closest?.("tr")?.querySelector("input[type=checkbox]")
  if (checkbox) checkbox.click()
}

export const bindBatchActions = function (doc = document) {
  delegate(doc, "[data-batch-action-item]", "confirm", batchActionConfirm)
  delegate(doc, "[data-batch-action-item]", "confirm:complete", batchActionConfirmComplete)
  delegate(doc, "[data-batch-action-item]", "click", batchActionClick)
  delegate(doc, "form[data-batch-action-form]", "submit", batchActionFormSubmit)
  delegate(doc, ".batch-actions-toggle-all", "change", toggleAllChange)
  delegate(doc, ".batch-actions-resource-selection", "change", toggleCheckboxChange)
  delegate(doc, ".paginated-collection tbody td", "click", tableRowClick)

  const sync = () => syncBatchActionAvailability(doc)
  doc.addEventListener("turbo:load", sync)
  if (typeof window !== "undefined") window.addEventListener("pageshow", sync)
  if (doc.readyState !== "loading") sync()
  else doc.addEventListener("DOMContentLoaded", sync)
}

if (typeof document !== "undefined") bindBatchActions(document)
