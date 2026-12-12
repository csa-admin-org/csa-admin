import { Controller } from "@hotwired/stimulus"

const RESULT_LIMIT = 20
const MAX_DROPDOWN_HEIGHT = 256
const MIN_DROPDOWN_HEIGHT = 120
const FLIP_THRESHOLD = 160
const VIEWPORT_PADDING = 8

export default class extends Controller {
  static values = {
    placeholder: String,
    empty: String,
    more: String,
    clear: String
  }

  connect() {
    if (!this.shouldEnhance()) return

    this.enhanced = true
    this.query = ""
    this.activeIndex = -1
    this.options = this.readOptions()
    this.onPointerDown = this.onPointerDown.bind(this)
    this.onMorph = this.onMorph.bind(this)
    this.onViewportChange = this.onViewportChange.bind(this)

    this.build()
    this.input.value = this.selectedLabel()
    this.toggleClear()
    document.addEventListener("pointerdown", this.onPointerDown)
    document.addEventListener("turbo:morph", this.onMorph)
    window.addEventListener("scroll", this.onViewportChange, { passive: true })
    window.addEventListener("resize", this.onViewportChange, { passive: true })
  }

  disconnect() {
    if (!this.enhanced) return

    document.removeEventListener("pointerdown", this.onPointerDown)
    document.removeEventListener("turbo:morph", this.onMorph)
    window.removeEventListener("scroll", this.onViewportChange)
    window.removeEventListener("resize", this.onViewportChange)
    this.field?.remove()
    this.list?.remove()
    this.element.classList.remove("searchable-select-native")
    this.element.tabIndex = 0
    this.element.removeAttribute("aria-hidden")
    if (this.wasRequired) this.element.required = true
  }

  onMorph() {
    if (!this.element.isConnected || !this.shouldEnhance()) return

    this.options = this.readOptions()
    if (!this.field?.isConnected) {
      this.build()
    } else {
      this.syncNativeAttributes()
    }
    this.input.value = this.selectedLabel()
    this.toggleClear()
  }

  shouldEnhance() {
    if (this.element.disabled) return false

    return this.enabledOptions().length >= 2
  }

  enabledOptions() {
    return [...this.element.options].filter((option) => option.value && !option.disabled)
  }

  readOptions() {
    return this.enabledOptions().map((option) => ({
      value: option.value,
      label: option.label,
      search: option.dataset.search || "",
      recent: option.dataset.recent === "true",
      group: option.parentElement?.tagName === "OPTGROUP" ? option.parentElement.label : null
    }))
  }

  build() {
    const parent = this.element.parentElement
    parent.classList.add("searchable-select")

    this.field = document.createElement("div")
    this.field.className = "searchable-select-field"

    this.input = document.createElement("input")
    this.input.type = "text"
    this.input.className = "searchable-select-input"
    this.input.placeholder = this.placeholderValue
    this.input.setAttribute("role", "combobox")
    this.input.setAttribute("aria-autocomplete", "list")
    this.input.setAttribute("aria-expanded", "false")
    this.input.setAttribute("autocomplete", "off")
    this.input.setAttribute("autocorrect", "off")
    this.input.setAttribute("autocapitalize", "off")
    this.input.setAttribute("spellcheck", "false")
    this.input.setAttribute("enterkeyhint", "search")
    this.input.setAttribute("form", "")

    this.clearButton = document.createElement("button")
    this.clearButton.type = "button"
    this.clearButton.className = "searchable-select-clear"
    this.clearButton.hidden = true
    this.clearButton.setAttribute("aria-label", this.clearValue)
    this.clearButton.innerHTML =
      "<svg viewBox='0 0 24 24' aria-hidden='true'><path d='M18 6 6 18M6 6l12 12'/></svg>"

    this.list = document.createElement("div")
    this.list.className = "searchable-select-list"
    this.list.hidden = true

    this.listbox = document.createElement("div")
    this.listbox.setAttribute("role", "listbox")
    this.listbox.id = `${this.element.id}-listbox`
    this.input.setAttribute("aria-controls", this.listbox.id)

    this.statusNote = document.createElement("div")
    this.statusNote.className = "searchable-select-note"
    this.statusNote.setAttribute("role", "status")
    this.statusNote.setAttribute("aria-live", "polite")

    this.list.append(this.listbox, this.statusNote)

    this.field.append(this.input, this.clearButton, this.list)
    this.element.after(this.field)
    this.input.id = `${this.element.id}-search`
    this.syncNativeAttributes()

    this.input.addEventListener("focus", () => {
      if (this.input.dataset.skipOpenOnFocus) {
        delete this.input.dataset.skipOpenOnFocus
        return
      }
      this.open()
    })
    this.input.addEventListener("click", () => {
      if (this.list.hidden) this.open()
    })
    this.input.addEventListener("blur", () => this.onBlur())
    this.input.addEventListener("keydown", (event) => this.onKeydown(event))
    // Not a submitted field. Keystrokes must not look like form edits.
    this.input.addEventListener("input", (event) => {
      event.stopPropagation()
      this.onInput()
    })
    this.input.addEventListener("change", (event) => event.stopPropagation())
    this.clearButton.addEventListener("pointerdown", (event) => event.preventDefault())
    this.clearButton.addEventListener("click", () => this.clearSelection())
    this.list.addEventListener("pointerdown", (event) => this.onListPointerDown(event))
  }

  syncNativeAttributes() {
    this.element.parentElement?.classList.add("searchable-select")
    this.element.classList.add("searchable-select-native")
    this.element.tabIndex = -1
    this.element.setAttribute("aria-hidden", "true")

    if (this.element.required) this.wasRequired = true
    if (this.wasRequired) {
      this.element.required = false
      this.input.setAttribute("aria-required", "true")
    } else {
      this.input.removeAttribute("aria-required")
    }

    for (const attr of ["aria-invalid", "aria-describedby"]) {
      const value = this.element.getAttribute(attr)
      if (value) this.input.setAttribute(attr, value)
      else this.input.removeAttribute(attr)
    }

    const label =
      this.element.labels?.[0] ||
      this.element.parentElement?.querySelector(`label[for="${CSS.escape(this.element.id)}"]`) ||
      this.element.parentElement?.querySelector(`label[for="${CSS.escape(this.input.id)}"]`)
    if (label) {
      label.htmlFor = this.input.id
      if (!label.id && this.element.id) label.id = `${this.element.id}-label`
      if (label.id) this.listbox.setAttribute("aria-labelledby", label.id)
    }
  }

  open() {
    if (!this.list.hidden && this.query === "" && this.input.value === "") return

    this.query = ""
    this.activeIndex = 0
    this.input.value = ""
    this.toggleClear()
    if (this.recentOptions().length === 0) {
      this.hideList()
      return
    }

    this.showList()
  }

  onBlur() {
    setTimeout(() => {
      if (!this.field.isConnected) return
      if (this.field.contains(document.activeElement)) return

      this.close()
    }, 0)
  }

  close() {
    this.hideList()
    this.input.value = this.selectedLabel()
    this.query = ""
    this.toggleClear()
  }

  onInput() {
    this.query = this.input.value
    this.activeIndex = 0
    this.toggleClear()
    if (!this.normalize(this.query) && this.recentOptions().length === 0) {
      this.hideList()
      return
    }

    this.showList()
  }

  onKeydown(event) {
    if (event.key === "Escape") {
      if (!this.list.hidden) {
        event.preventDefault()
        this.close()
      }
      return
    }

    if (event.key === "ArrowDown") {
      event.preventDefault()
      this.move(1)
      return
    }

    if (event.key === "ArrowUp") {
      event.preventDefault()
      this.move(-1)
      return
    }

    if (event.key === "Enter" && !this.list.hidden) {
      event.preventDefault()
      const match = this.matches()[this.activeIndex]
      if (match) this.choose(match)
    }
  }

  move(step) {
    if (!this.normalize(this.query) && this.recentOptions().length === 0) return

    const matches = this.matches()
    if (matches.length === 0) {
      this.showList()
      return
    }

    if (this.list.hidden) {
      this.showList()
      return
    }

    this.activeIndex = (this.activeIndex + step + matches.length) % matches.length
    this.render(matches)
  }

  onListPointerDown(event) {
    const row = event.target.closest("[data-value]")
    if (!row) return

    event.preventDefault()
    const match = this.options.find((option) => option.value === row.dataset.value)
    if (match) this.choose(match)
  }

  onPointerDown(event) {
    if (this.field.contains(event.target) || this.list.contains(event.target)) return

    this.close()
  }

  onViewportChange() {
    if (!this.list.hidden) this.positionList()
  }

  clearSelection() {
    this.element.value = ""
    this.element.dispatchEvent(new Event("change", { bubbles: true }))
    this.input.value = ""
    this.query = ""
    this.activeIndex = 0
    this.toggleClear()
    if (this.recentOptions().length === 0) this.hideList()
    else this.showList()
    this.input.focus()
  }

  choose(option) {
    this.element.value = option.value
    this.element.dispatchEvent(new Event("change", { bubbles: true }))
    this.input.value = option.label
    this.query = ""
    this.hideList()
    this.toggleClear()
  }

  showList() {
    this.list.hidden = false
    this.input.setAttribute("aria-expanded", "true")
    this.render(this.matches())
    this.positionList()
  }

  hideList() {
    this.list.hidden = true
    this.list.classList.remove("is-flipped")
    this.list.style.maxHeight = ""
    this.input.setAttribute("aria-expanded", "false")
    this.input.removeAttribute("aria-activedescendant")
  }

  positionList() {
    const fieldRect = this.field.getBoundingClientRect()
    const adminBar = document.querySelector(".admin-bar")
    const topBound = adminBar ? Math.max(0, adminBar.getBoundingClientRect().bottom) : 0
    const stickyActions = this.element.closest("form")?.querySelector("fieldset.actions.is-stuck")
    const bottomBound = stickyActions
      ? Math.min(window.innerHeight, stickyActions.getBoundingClientRect().top)
      : window.innerHeight

    const spaceBelow = bottomBound - fieldRect.bottom - VIEWPORT_PADDING
    const spaceAbove = fieldRect.top - topBound - VIEWPORT_PADDING
    const flip = spaceBelow < FLIP_THRESHOLD && spaceAbove > spaceBelow

    this.list.classList.toggle("is-flipped", flip)
    const available = flip ? spaceAbove : spaceBelow
    const maxHeight = Math.max(
      MIN_DROPDOWN_HEIGHT,
      Math.min(MAX_DROPDOWN_HEIGHT, Math.floor(available))
    )
    this.list.style.maxHeight = `${maxHeight}px`
  }

  recentOptions() {
    return this.options.filter((option) => option.recent)
  }

  matches() {
    const tokens = this.normalize(this.query).split(/\s+/).filter(Boolean)
    if (tokens.length === 0) return this.recentOptions()

    return this.options.filter((option) => {
      const haystack = this.normalize(`${option.label} ${option.search}`)
      return tokens.every((token) => haystack.includes(token))
    })
  }

  render(matches) {
    const visible = matches.slice(0, RESULT_LIMIT)
    const truncated = matches.length > RESULT_LIMIT
    this.listbox.replaceChildren()

    if (visible.length === 0) {
      this.input.removeAttribute("aria-activedescendant")
      this.statusNote.textContent = this.query ? this.emptyValue : this.placeholderValue
      return
    }

    let container = this.listbox
    if (!this.query && visible[0]?.group) {
      const group = document.createElement("div")
      group.setAttribute("role", "group")
      const heading = this.groupHeading(visible[0].group)
      heading.id = `${this.listbox.id}-group-0`
      group.setAttribute("aria-labelledby", heading.id)
      group.append(heading)
      this.listbox.append(group)
      container = group
    }

    visible.forEach((option, index) => {
      const row = document.createElement("div")
      row.className = "searchable-select-option"
      row.setAttribute("role", "option")
      row.dataset.value = option.value
      row.id = `${this.listbox.id}-option-${index}`
      row.textContent = option.label
      row.setAttribute("aria-selected", index === this.activeIndex ? "true" : "false")
      if (index === this.activeIndex) {
        row.classList.add("is-active")
        this.input.setAttribute("aria-activedescendant", row.id)
      }
      container.append(row)
    })

    this.statusNote.textContent = truncated ? this.moreValue : ""

    this.listbox.querySelector(".is-active")?.scrollIntoView({ block: "nearest" })
  }

  groupHeading(label) {
    const heading = document.createElement("div")
    heading.className = "searchable-select-group"
    heading.setAttribute("role", "presentation")
    heading.textContent = label
    return heading
  }

  toggleClear() {
    this.clearButton.hidden = this.input.value === ""
  }

  selectedLabel() {
    const option = this.element.selectedOptions[0]
    if (!option?.value) return ""

    return option.label
  }

  normalize(text) {
    return text
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLowerCase()
  }
}
