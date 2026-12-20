import { Lexical } from "lexxy"
import { ICONS, getLiquidConfig, lexxyLabel } from "admin/lexxy/config"
import {
  $createHighlightBlockNode,
  $createLowlightBlockNode,
  $isButtonBlockNode,
  $isHighlightBlockNode,
  $isLowlightBlockNode
} from "admin/lexxy/liquid_blocks_extension"

const {
  $createParagraphNode,
  $getNodeByKey,
  $getSelection,
  $isNodeSelection,
  $isRangeSelection,
  COMMAND_PRIORITY_HIGH,
  KEY_DOWN_COMMAND
} = Lexical

function findActiveBlockNode() {
  const selection = $getSelection()
  if (!selection) return null

  const candidates = []
  if ($isRangeSelection(selection)) {
    candidates.push(selection.anchor.getNode())
  } else if ($isNodeSelection(selection)) {
    candidates.push(...selection.getNodes())
  }

  for (const start of candidates) {
    let current = start
    while (current) {
      if (
        $isButtonBlockNode(current) ||
        $isHighlightBlockNode(current) ||
        $isLowlightBlockNode(current)
      ) {
        return current
      }
      current = current.getParent()
    }
  }
  return null
}

function unwrapBlockNode(editor, nodeKey) {
  editor.update(() => {
    const node = $getNodeByKey(nodeKey)
    if (!node) return

    const children = node.getChildren()
    if (children.length === 0) {
      const p = $createParagraphNode()
      node.replace(p)
      p.selectStart()
      return
    }
    const first = children[0]
    for (const child of children) {
      node.insertBefore(child)
    }
    node.remove()
    first.selectStart?.()
  })
}

function removeBlockNode(editor, nodeKey) {
  editor.update(() => {
    const node = $getNodeByKey(nodeKey)
    if (!node) return

    const next = node.getNextSibling()
    const prev = node.getPreviousSibling()
    node.remove()
    if (next) next.selectStart?.()
    else if (prev) prev.selectEnd?.()
  })
}

function swapHighlightNode(editor, nodeKey, targetKind) {
  editor.update(() => {
    const node = $getNodeByKey(nodeKey)
    if (!node) return

    const replacement =
      targetKind === "lowlight" ? $createLowlightBlockNode() : $createHighlightBlockNode()
    for (const child of node.getChildren()) {
      replacement.append(child)
    }
    node.replace(replacement)
    replacement.selectEnd()
  })
}

export class LiquidBlockTools {
  #editorElement
  #editor
  #container
  #group
  #popover
  #activeKey = null
  #activeType = null
  #popoverOpen = false
  #resizeObserver = null
  #cleanups = []

  constructor(editorElement, editor) {
    this.#editorElement = editorElement
    this.#editor = editor

    // Remove any stale tools container left over from a Turbo cache restore.
    editorElement
      .querySelectorAll(":scope > .lexxy-liquid-block-tools")
      .forEach((el) => el.remove())

    this.#container = document.createElement("div")
    this.#container.className = "lexxy-liquid-block-tools"
    this.#container.setAttribute("role", "toolbar")
    this.#container.setAttribute("aria-label", lexxyLabel("Block options"))
    this.#container.hidden = true

    this.#group = document.createElement("div")
    this.#group.className = "lexxy-liquid-block-tools__group"
    this.#container.appendChild(this.#group)

    this.#popover = document.createElement("div")
    this.#popover.className = "lexxy-liquid-block-tools__popover"
    this.#popover.hidden = true
    this.#container.appendChild(this.#popover)

    editorElement.appendChild(this.#container)

    const onKeydown = (event) => {
      if (event.key === "Escape" && this.#container.contains(document.activeElement)) {
        event.preventDefault()
        this.#closePopover()
        this.#editor.focus()
      }
    }

    const onOutsidePointerDown = (event) => {
      if (!this.#popoverOpen) return
      if (!this.#container.contains(event.target)) {
        this.#closePopover()
      }
    }

    this.#container.addEventListener("keydown", onKeydown)
    document.addEventListener("pointerdown", onOutsidePointerDown)
    this.#cleanups.push(
      () => this.#container.removeEventListener("keydown", onKeydown),
      () => document.removeEventListener("pointerdown", onOutsidePointerDown)
    )

    this.#resizeObserver = new ResizeObserver(() => this.#reposition())
    this.#resizeObserver.observe(editorElement)

    this.#cleanups.push(
      editor.registerUpdateListener(({ editorState }) => {
        if (this.#popoverOpen && this.#container.contains(document.activeElement)) return
        editorState.read(() => this.#syncFromSelection())
      }),
      editor.registerCommand(
        KEY_DOWN_COMMAND,
        (event) => {
          if (event.altKey && event.key === "F10" && !this.#container.hidden) {
            event.preventDefault()
            this.#group.querySelector("button")?.focus()
            return true
          }
          return false
        },
        COMMAND_PRIORITY_HIGH
      )
    )
  }

  dispose() {
    this.#resizeObserver?.disconnect()
    while (this.#cleanups.length) {
      this.#cleanups.pop()()
    }
    this.#container.remove()
  }

  #syncFromSelection() {
    const node = findActiveBlockNode()
    if (!node) {
      if (!this.#popoverOpen) this.#hide()
      return
    }

    const key = node.getKey()
    const type = node.getType()
    const meta = this.#readNodeMeta(node)

    const metaChanged = this.#container.dataset.meta !== JSON.stringify(meta)
    if (key !== this.#activeKey || type !== this.#activeType || metaChanged) {
      this.#activeKey = key
      this.#activeType = type
      this.#container.dataset.meta = JSON.stringify(meta)
      this.#closePopover()
      this.#renderControls(type, meta)
    }

    this.#container.hidden = false
    this.#reposition()
  }

  #readNodeMeta(node) {
    if ($isButtonBlockNode(node)) {
      return { url: node.getUrl() }
    }
    return {}
  }

  #hide() {
    this.#activeKey = null
    this.#activeType = null
    this.#closePopover()
    this.#container.hidden = true
  }

  #closePopover() {
    this.#popoverOpen = false
    this.#popover.hidden = true
    this.#popover.replaceChildren()
  }

  #reposition() {
    if (this.#container.hidden || !this.#activeKey) return
    const dom = this.#editor.getElementByKey(this.#activeKey)
    if (!dom || dom.getClientRects().length === 0) {
      this.#hide()
      return
    }

    const editorRect = this.#editorElement.getBoundingClientRect()
    const nodeRect = dom.getBoundingClientRect()
    const top = Math.max(4, nodeRect.top - editorRect.top - 34)
    const right = Math.max(4, editorRect.right - nodeRect.right)

    this.#container.style.top = `${top}px`
    this.#container.style.right = `${right}px`
    this.#container.style.left = "auto"
  }

  #renderControls(type, meta) {
    this.#group.replaceChildren()

    if (type === "liquid_button") {
      const urlBtn = this.#makeButton({
        html: `${ICONS.link}<span>${this.#escapeHtml(meta.url || lexxyLabel("Set link"))}</span>`,
        title: lexxyLabel("Button link"),
        className: "lexxy-liquid-block-tools__btn lexxy-liquid-block-tools__btn--label",
        onClick: () => this.#toggleButtonUrlPopover(meta.url)
      })
      this.#group.appendChild(urlBtn)
    } else if (type === "liquid_highlight") {
      this.#group.appendChild(
        this.#makeButton({
          html: `${ICONS.swap}<span>${this.#escapeHtml(lexxyLabel("Lowlight"))}</span>`,
          title: lexxyLabel("Switch to lowlight"),
          className: "lexxy-liquid-block-tools__btn lexxy-liquid-block-tools__btn--label",
          onClick: () => swapHighlightNode(this.#editor, this.#activeKey, "lowlight")
        })
      )
      this.#group.appendChild(
        this.#makeButton({
          html: ICONS.unwrap,
          title: lexxyLabel("Unwrap block"),
          className: "lexxy-liquid-block-tools__btn",
          onClick: () => unwrapBlockNode(this.#editor, this.#activeKey)
        })
      )
    } else if (type === "liquid_lowlight") {
      this.#group.appendChild(
        this.#makeButton({
          html: `${ICONS.swap}<span>${this.#escapeHtml(lexxyLabel("Highlight"))}</span>`,
          title: lexxyLabel("Switch to highlight"),
          className: "lexxy-liquid-block-tools__btn lexxy-liquid-block-tools__btn--label",
          onClick: () => swapHighlightNode(this.#editor, this.#activeKey, "highlight")
        })
      )
      this.#group.appendChild(
        this.#makeButton({
          html: ICONS.unwrap,
          title: lexxyLabel("Unwrap block"),
          className: "lexxy-liquid-block-tools__btn",
          onClick: () => unwrapBlockNode(this.#editor, this.#activeKey)
        })
      )
    }

    this.#group.appendChild(
      this.#makeButton({
        html: ICONS.trash,
        title: lexxyLabel("Remove"),
        className: "lexxy-liquid-block-tools__btn lexxy-liquid-block-tools__remove",
        onClick: () => removeBlockNode(this.#editor, this.#activeKey)
      })
    )
  }

  #toggleButtonUrlPopover(currentUrl) {
    if (this.#popoverOpen) {
      this.#closePopover()
      return
    }
    this.#popover.replaceChildren()
    this.#popoverOpen = true
    this.#popover.hidden = false

    const form = document.createElement("div")
    form.className = "lexxy-liquid-block-tools__form"

    const input = document.createElement("input")
    input.type = "text"
    input.className = "input"
    input.value = currentUrl || ""
    input.placeholder = "member.page_url"
    input.setAttribute("autocapitalize", "off")
    input.setAttribute("spellcheck", "false")

    const apply = (rawVal) => {
      let next = rawVal.trim()
      if (!next || /\{%|\{\{|%\}|\}\}/.test(next)) {
        input.focus()
        return
      }
      // Auto-quote bare https:// or mailto: literal URLs for Liquid::ButtonBlock,
      // percent-encoding quotes/angle brackets/spaces so they cannot break out.
      if (/^(?:https?:\/\/|mailto:)/i.test(next) && !/^["']/.test(next)) {
        next = `"${next
          .replace(/"/g, "%22")
          .replace(/'/g, "%27")
          .replace(/</g, "%3C")
          .replace(/>/g, "%3E")
          .replace(/\s+/g, "%20")}"`
      }
      const key = this.#activeKey
      this.#editor.update(() => {
        const node = $getNodeByKey(key)
        if ($isButtonBlockNode(node)) node.setUrl(next)
      })
      this.#closePopover()
      this.#editor.focus()
    }

    input.addEventListener("keydown", (event) => {
      if (event.key === "Enter") {
        event.preventDefault()
        event.stopPropagation()
        apply(input.value)
      }
    })

    const saveBtn = document.createElement("button")
    saveBtn.type = "button"
    saveBtn.className = "lexxy-liquid-block-tools__save"
    saveBtn.textContent = lexxyLabel("Save")
    saveBtn.addEventListener("click", (event) => {
      event.preventDefault()
      apply(input.value)
    })

    const row = document.createElement("div")
    row.className = "lexxy-liquid-block-tools__row"
    row.appendChild(input)
    row.appendChild(saveBtn)
    form.appendChild(row)

    const { urls } = getLiquidConfig(this.#editorElement)
    if (urls?.length) {
      const picks = document.createElement("div")
      picks.className = "lexxy-liquid-url-picks"
      for (const urlVar of urls) {
        const chip = document.createElement("button")
        chip.type = "button"
        chip.className = "lexxy-liquid-url-pick"
        if (urlVar === currentUrl) chip.classList.add("is-active")
        chip.textContent = urlVar
        chip.addEventListener("click", (event) => {
          event.preventDefault()
          apply(urlVar)
        })
        picks.appendChild(chip)
      }
      form.appendChild(picks)
    }

    this.#popover.appendChild(form)
    input.focus()
    input.select()
  }

  #makeButton({ html, title, className, onClick }) {
    const button = document.createElement("button")
    button.type = "button"
    button.className = className
    button.title = title
    button.setAttribute("aria-label", title)
    button.innerHTML = html
    button.addEventListener("mousedown", (event) => event.preventDefault())
    button.addEventListener("click", (event) => {
      event.preventDefault()
      event.stopPropagation()
      onClick()
    })
    return button
  }

  #escapeHtml(text) {
    return String(text)
      .replaceAll("&", "&amp;")
      .replaceAll("<", "&lt;")
      .replaceAll(">", "&gt;")
      .replaceAll('"', "&quot;")
  }
}
