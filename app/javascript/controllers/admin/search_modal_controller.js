import { Controller } from "@hotwired/stimulus"
import { debounce } from "throttle-debounce"
import { listNavigation } from "admin/list_navigation"

export default class extends Controller {
  static targets = ["dialog", "input", "results", "hint", "form", "trigger", "shortQuery", "status"]
  static values = {
    initialQuery: String,
    triggerTitleMac: String,
    triggerTitleOther: String
  }

  initialize() {
    this.submitForm = debounce(200, this.submitForm)
    this.handleResultsMouseMove = this.handleResultsMouseMove.bind(this)
  }

  connect() {
    const nav = listNavigation()
    this._highlightItem = nav._highlightItem
    this._clearHighlight = nav._clearHighlight
    this.resetListSelection = nav.resetListSelection

    this.selectedIndex = -1
    this.showHint = false
    this.keyboardMode = false

    if (window.matchMedia("(pointer: fine)").matches) {
      const platform = this.isMac ? "mac" : "other"
      this.hintTarget.querySelector(`[data-platform="${platform}"]`)?.classList.remove("is-hidden")
    }

    this.resultsTarget.addEventListener("mousemove", this.handleResultsMouseMove)
    this.applyTriggerTitle()

    if (this.initialQueryValue) {
      requestAnimationFrame(() => {
        this.inputTarget.value = this.initialQueryValue
        this.open({ viaShortcut: true })
        // Place cursor at end of input so the user can continue typing
        const len = this.inputTarget.value.length
        this.inputTarget.setSelectionRange(len, len)
        this.search()

        // Clean up the URL param without a page reload
        const url = new URL(window.location)
        url.searchParams.delete("search")
        history.replaceState(history.state, "", url)
      })
    }
  }

  disconnect() {
    this.submitForm.cancel({ upcomingOnly: true })
    cancelAnimationFrame(this._announceFrame)
    this.resultsTarget.removeEventListener("mousemove", this.handleResultsMouseMove)
    if (this.isOpen) this.unlockPage()
  }

  openViaShortcut() {
    this.open({ viaShortcut: true })
  }

  openViaClick(event) {
    event.preventDefault()
    this.open({ viaShortcut: false })
  }

  open({ viaShortcut = false } = {}) {
    if (!this.isOpen) {
      this.previousFocus = viaShortcut ? document.activeElement : this.triggerTarget
      this.navigating = false
      this.dialogTarget.showModal()
    }

    this.lockPage()
    this.inputTarget.focus()
    this.inputTarget.select()

    const query = this.inputTarget.value.trim()
    const tooShort = this.queryTooShort(query)
    this.showHint = !viaShortcut
    this.toggleHint(this.showHint && query.length === 0)
    this.toggleShortQuery(tooShort && query.length > 0)
    if (!tooShort && this.resultItems.length > 0) {
      this.resetListSelection()
    }
    this.syncCombobox()
  }

  close(event) {
    if (!this.isOpen) return

    event?.preventDefault()
    this.dialogTarget.close()
  }

  closeOnBackdrop(event) {
    if (event.target !== this.dialogTarget) return

    this.close(event)
  }

  closed() {
    const items = this.resultItems
    this.submitForm.cancel({ upcomingOnly: true })
    this.selectedIndex = -1
    this._clearHighlight(items)
    this.setKeyboardMode(false, items)
    this.unlockPage()
    this.toggleHint(false)
    this.toggleShortQuery(false)
    this.announce("")
    this.syncCombobox()

    const returnTarget = this.previousFocus
    const shouldRestore = !this.navigating
    this.previousFocus = null
    this.navigating = false

    if (shouldRestore) {
      const target =
        returnTarget && returnTarget !== document.body && returnTarget.isConnected
          ? returnTarget
          : this.hasTriggerTarget
            ? this.triggerTarget
            : null
      target?.focus()
    }
  }

  search() {
    const query = this.inputTarget.value.trim()
    if (this.queryTooShort(query)) {
      this.submitForm.cancel({ upcomingOnly: true })
      this.resultsTarget.innerHTML = ""
      this.selectedIndex = -1
      this.setKeyboardMode(false, [])
      const showShortQuery = query.length > 0
      this.toggleShortQuery(showShortQuery)
      this.toggleHint(this.showHint && query.length === 0)
      this.announce(
        showShortQuery && this.hasShortQueryTarget ? this.shortQueryTarget.textContent.trim() : ""
      )
      this.syncCombobox()
      return
    }

    this.toggleHint(false)
    this.toggleShortQuery(false)
    this.announce("")

    this.submitForm()
  }

  submitForm() {
    this.formTarget.requestSubmit()
  }

  resetSelection() {
    if (!this.isOpen || this.queryTooShort(this.inputTarget.value)) {
      if (this.queryTooShort(this.inputTarget.value)) {
        this.resultsTarget.innerHTML = ""
        this.syncCombobox()
      }
      return
    }

    this.resetListSelection()
    this.syncCombobox()
    const status = this.resultsTarget.querySelector("[data-search-status]")?.dataset.searchStatus
    this.announce(status || "")
  }

  navigateDown(event) {
    if (!this.isOpen) return

    event.preventDefault()
    const items = this.resultItems
    if (items.length === 0) return

    this.selectedIndex = Math.min(this.selectedIndex + 1, items.length - 1)
    this._highlightItem(items)
    this.setKeyboardMode(true, items)
    this.syncCombobox()
  }

  navigateUp(event) {
    if (!this.isOpen) return

    event.preventDefault()
    const items = this.resultItems
    if (items.length === 0) return

    if (this.selectedIndex <= 0) {
      this.selectedIndex = -1
      this._clearHighlight(items)
      this.setKeyboardMode(true, items)
      this.syncCombobox()
      this.inputTarget.focus()
      return
    }

    this.selectedIndex = this.selectedIndex - 1
    this._highlightItem(items)
    this.setKeyboardMode(true, items)
    this.syncCombobox()
  }

  selectCurrent(event) {
    if (!this.isOpen || event.isComposing) return
    if (event.target !== this.inputTarget) return

    const items = this.resultItems
    const index = this.selectedIndex
    if (index >= 0 && index < items.length) {
      event.preventDefault()
      this.navigating = true
      this.close()
      items[index].click()
    } else if (this.queryTooShort(this.inputTarget.value)) {
      event.preventDefault()
    } else {
      this.submitForm.cancel({ upcomingOnly: true })
    }
  }

  selectItem() {
    // Let the link navigate naturally, just close the modal
    this.navigating = true
    this.close()
  }

  setKeyboardMode(active, items = this.resultItems) {
    this.keyboardMode = active
    items.forEach((item, index) => {
      if (!active) {
        item.style.backgroundColor = ""
        return
      }
      if (index === this.selectedIndex) {
        item.style.backgroundColor = ""
        return
      }
      item.style.backgroundColor = "transparent"
    })
  }

  handleResultsMouseMove(event) {
    if (!this.isOpen) return

    const hoveredItem = event.target.closest("[data-search-result]")
    const items = this.resultItems
    const hoveredIndex = hoveredItem ? items.indexOf(hoveredItem) : -1

    this.selectedIndex = hoveredIndex
    this._clearHighlight(items)
    if (this.keyboardMode) {
      this.setKeyboardMode(false, items)
    }
    this.syncCombobox()
  }

  lockPage() {
    document.body.classList.add("is-scroll-locked")
  }

  unlockPage() {
    document.body.classList.remove("is-scroll-locked")
  }

  toggleHint(visible) {
    this.hintTarget.classList.toggle("is-hidden", !visible)
  }

  toggleShortQuery(visible) {
    if (!this.hasShortQueryTarget) return

    this.shortQueryTarget.classList.toggle("is-hidden", !visible)
  }

  announce(message) {
    if (!this.hasStatusTarget) return

    cancelAnimationFrame(this._announceFrame)
    this.statusTarget.textContent = ""
    if (message) {
      this._announceFrame = requestAnimationFrame(() => {
        if (this.hasStatusTarget) this.statusTarget.textContent = message
      })
    }
  }

  applyTriggerTitle() {
    if (!this.hasTriggerTarget) return

    const title = this.isMac ? this.triggerTitleMacValue : this.triggerTitleOtherValue
    if (!title) return

    this.triggerTarget.title = title
  }

  queryTooShort(query) {
    const value = query.toString().trim()
    return value.length < 2 || (value.length < 3 && !/^\d+$/.test(value))
  }

  syncCombobox() {
    const items = this.resultItems
    const listbox = this.resultsTarget.querySelector("[role='listbox']")
    const expanded = this.isOpen && items.length > 0
    this.inputTarget.setAttribute("aria-expanded", expanded ? "true" : "false")

    if (listbox) {
      this.inputTarget.setAttribute("aria-controls", listbox.id)
    } else {
      this.inputTarget.removeAttribute("aria-controls")
    }

    let activeId = ""
    items.forEach((item, index) => {
      if (!item.id) item.id = `search-option-${index}`
      const selected = index === this.selectedIndex
      item.setAttribute("aria-selected", selected ? "true" : "false")
      if (selected) activeId = item.id
    })

    if (activeId) {
      this.inputTarget.setAttribute("aria-activedescendant", activeId)
    } else {
      this.inputTarget.removeAttribute("aria-activedescendant")
    }
  }

  get resultItems() {
    return Array.from(this.resultsTarget.querySelectorAll("[data-search-result]"))
  }

  get isOpen() {
    return this.dialogTarget.open
  }

  get isMac() {
    return /Mac|iPhone|iPod|iPad/i.test(navigator.platform || navigator.userAgent)
  }
}
