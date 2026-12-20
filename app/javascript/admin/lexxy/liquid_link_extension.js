import { Extension, Lexical } from "lexxy"
import { getLiquidConfig } from "admin/lexxy/config"

const { ElementNode, $getSelection, $isRangeSelection, $createTextNode } = Lexical

function isLiquidHref(href) {
  if (!href) return false
  const trimmed = href.trim()
  return trimmed.startsWith("{{") || /^%7b%7b/i.test(trimmed)
}

function decodeLiquidHref(href) {
  const normalized = href
    .trim()
    .replace(/%7b%7b/gi, "{{")
    .replace(/%7d%7d/gi, "}}")
  return normalized.replace(/\{\{.*?\}\}/g, (expr) =>
    expr.replace(/%20/gi, " ").replace(/%7b/gi, "{").replace(/%7d/gi, "}")
  )
}

export class LiquidLinkNode extends ElementNode {
  __url
  __target
  __rel

  static getType() {
    return "liquid_link"
  }

  static clone(node) {
    return new LiquidLinkNode(node.__url, node.__target, node.__rel, node.__key)
  }

  constructor(url = "", target = null, rel = null, key) {
    super(key)
    this.__url = url
    this.__target = target
    this.__rel = rel
  }

  getUrl() {
    return this.getLatest().__url
  }

  setUrl(url) {
    const writable = this.getWritable()
    writable.__url = url
  }

  getTarget() {
    return this.getLatest().__target
  }

  getRel() {
    return this.getLatest().__rel
  }

  isInline() {
    return true
  }

  canInsertTextBefore() {
    return false
  }

  canInsertTextAfter() {
    return false
  }

  canBeEmpty() {
    return false
  }

  extractWithChild() {
    return true
  }

  createDOM() {
    const element = document.createElement("a")
    element.className = "lexxy-liquid-link"
    element.setAttribute("href", this.__url)
    if (this.__target) element.setAttribute("target", this.__target)
    if (this.__rel) element.setAttribute("rel", this.__rel)
    return element
  }

  updateDOM(prevNode, dom) {
    if (prevNode.__url !== this.__url) dom.setAttribute("href", this.__url)
    if (prevNode.__target !== this.__target) {
      if (this.__target) dom.setAttribute("target", this.__target)
      else dom.removeAttribute("target")
    }
    if (prevNode.__rel !== this.__rel) {
      if (this.__rel) dom.setAttribute("rel", this.__rel)
      else dom.removeAttribute("rel")
    }
    return false
  }

  exportDOM() {
    const element = document.createElement("a")
    element.setAttribute("href", this.__url)
    if (this.__target) element.setAttribute("target", this.__target)
    if (this.__rel) element.setAttribute("rel", this.__rel)
    return { element }
  }

  static importDOM() {
    return {
      a: (domNode) => {
        const href = domNode.getAttribute("href")
        if (!isLiquidHref(href)) return null

        return {
          conversion: () => ({
            node: $createLiquidLinkNode(
              decodeLiquidHref(href),
              domNode.getAttribute("target"),
              domNode.getAttribute("rel")
            )
          }),
          priority: 2
        }
      }
    }
  }

  exportJSON() {
    return {
      ...super.exportJSON(),
      type: "liquid_link",
      url: this.__url,
      target: this.__target,
      rel: this.__rel,
      version: 1
    }
  }

  static importJSON(serializedNode) {
    return $createLiquidLinkNode(serializedNode.url, serializedNode.target, serializedNode.rel)
  }
}

export function $createLiquidLinkNode(url, target = null, rel = null) {
  return new LiquidLinkNode(url, target, rel)
}

export function $isLiquidLinkNode(node) {
  return node instanceof LiquidLinkNode
}

function findAncestorLiquidLink(node) {
  let current = node
  while (current) {
    if ($isLiquidLinkNode(current)) return current
    current = current.getParent()
  }
  return null
}

function getSelectedLiquidLink() {
  const selection = $getSelection()
  if (!$isRangeSelection(selection)) return null

  return (
    findAncestorLiquidLink(selection.anchor.getNode()) ||
    findAncestorLiquidLink(selection.focus.getNode())
  )
}

function isStandardLinkNode(node) {
  const type = node?.getType?.()
  return type === "link" || type === "autolink"
}

function findAncestorStandardLink(node) {
  let current = node
  while (current) {
    if (isStandardLinkNode(current)) return current
    current = current.getParent()
  }
  return null
}

function unwrapLinkNode(linkNode) {
  const children = linkNode.getChildren()
  for (const child of children) {
    linkNode.insertBefore(child)
  }
  linkNode.remove()
  return children
}

function applyLiquidLink(editor, url) {
  editor.update(() => {
    const selection = $getSelection()
    if (!$isRangeSelection(selection)) return

    const existing = getSelectedLiquidLink()
    if (existing) {
      existing.setUrl(url)
      return
    }

    const existingStandard =
      findAncestorStandardLink(selection.anchor.getNode()) ||
      findAncestorStandardLink(selection.focus.getNode())

    const linkNode = $createLiquidLinkNode(url, "_blank", "noreferrer noopener")
    if (selection.isCollapsed()) {
      if (existingStandard) {
        existingStandard.insertBefore(linkNode)
        for (const child of existingStandard.getChildren()) {
          linkNode.append(child)
        }
        existingStandard.remove()
      } else {
        linkNode.append($createTextNode(url))
        selection.insertNodes([linkNode])
      }
    } else {
      const extracted = selection.extract()
      const groups = new Map()
      for (const node of extracted) {
        const nodes = isStandardLinkNode(node)
          ? unwrapLinkNode(node)
          : node.isInline?.() || node.getType() === "text"
            ? [node]
            : []
        for (const inlineNode of nodes) {
          const parent = inlineNode.getParent()
          if (!parent) continue
          if (!groups.has(parent)) groups.set(parent, [])
          groups.get(parent).push(inlineNode)
        }
      }
      if (groups.size === 0) {
        linkNode.append($createTextNode(url))
        selection.insertNodes([linkNode])
      } else {
        for (const inlineNodes of groups.values()) {
          const blockLink = $createLiquidLinkNode(url, "_blank", "noreferrer noopener")
          inlineNodes[0].insertBefore(blockLink)
          for (const node of inlineNodes) {
            blockLink.append(node)
          }
        }
        if (existingStandard && existingStandard.isAttached()) {
          unwrapLinkNode(existingStandard)
        }
      }
    }
  })
}

function removeLiquidLink(editor) {
  let removed = false
  editor.update(() => {
    const link = getSelectedLiquidLink()
    if (!link) return

    for (const child of link.getChildren()) {
      link.insertBefore(child)
    }
    link.remove()
    removed = true
  })
  return removed
}

export class LiquidLinkExtension extends Extension {
  #cleanups = []

  get enabled() {
    return Boolean(this.editorConfig.get("liquidLinks"))
  }

  get allowedElements() {
    return [{ tag: "a", attributes: ["target", "rel"] }]
  }

  get lexicalExtension() {
    return this.defineExtension({
      name: "csa-admin/liquid-link",
      nodes: [LiquidLinkNode]
    })
  }

  initializeToolbar(lexxyToolbar) {
    this.#cleanupListeners()
    const dropdown = lexxyToolbar.querySelector("lexxy-link-dropdown")
    if (!dropdown) return

    const input = dropdown.querySelector("[data-dropdown-panel] input")
    const linkButton = dropdown.querySelector('[value="link"]')
    const unlinkButton = dropdown.querySelector('[value="unlink"]')
    const trigger = dropdown.querySelector("[data-dropdown-trigger]")
    const panel = dropdown.querySelector("[data-dropdown-panel]")
    if (!input || !linkButton || !unlinkButton || !panel) return

    const existingPattern = input.getAttribute("pattern") || "[a-zA-Z][a-zA-Z0-9+.\\-]*:.+|[\\/#].*"
    if (!existingPattern.includes("\\{\\{")) {
      input.setAttribute("pattern", `${existingPattern}|\\{\\{[^}]+\\}\\}`)
    }

    const editorElement = this.editorElement

    const prefillLiquidUrl = () => {
      const editor = editorElement.editor
      if (!editor) return

      requestAnimationFrame(() => {
        const liquidUrl = editor.getEditorState().read(() => getSelectedLiquidLink()?.getUrl())
        if (liquidUrl) input.value = liquidUrl
      })
    }

    const handleLiquidLinkSubmit = (event) => {
      const value = input.value.trim()
      const editor = editorElement.editor
      if (!isLiquidHref(value)) {
        // Switching an existing Liquid link to a regular URL: unwrap the outer
        // LiquidLinkNode first so Lexxy's own link handler replaces it cleanly
        // without leaving a nested <a> or stale Liquid href.
        if (editor) {
          editor.update(
            () => {
              const existing = getSelectedLiquidLink()
              if (!existing) return

              const wasCollapsed = $getSelection()?.isCollapsed?.()
              const children = unwrapLinkNode(existing)
              if (wasCollapsed && children.length > 0) {
                const first = children[0]
                const last = children[children.length - 1]
                const range = Lexical.$createRangeSelection()
                range.anchor.set(first.getKey(), 0, first.getType() === "text" ? "text" : "element")
                range.focus.set(
                  last.getKey(),
                  last.getType() === "text" ? last.getTextContentSize() : last.getChildrenSize(),
                  last.getType() === "text" ? "text" : "element"
                )
                Lexical.$setSelection(range)
              }
            },
            { discrete: true }
          )
        }
        return
      }

      event.preventDefault()
      event.stopImmediatePropagation()
      if (editor) applyLiquidLink(editor, value)
      dropdown.close?.()
    }

    const handleKeydown = (event) => {
      if (event.key !== "Enter") return
      handleLiquidLinkSubmit(event)
    }

    const handleUnlink = (event) => {
      const editor = editorElement.editor
      if (!editor) return

      const hasLiquidLink = editor.getEditorState().read(() => Boolean(getSelectedLiquidLink()))
      if (!hasLiquidLink) return

      event.preventDefault()
      event.stopImmediatePropagation()
      removeLiquidLink(editor)
      dropdown.close?.()
    }

    if (trigger) {
      trigger.addEventListener("click", prefillLiquidUrl)
      this.#cleanups.push(() => trigger.removeEventListener("click", prefillLiquidUrl))
    }
    linkButton.addEventListener("click", handleLiquidLinkSubmit, true)
    input.addEventListener("keydown", handleKeydown, true)
    unlinkButton.addEventListener("click", handleUnlink, true)
    this.#cleanups.push(
      () => linkButton.removeEventListener("click", handleLiquidLinkSubmit, true),
      () => input.removeEventListener("keydown", handleKeydown, true),
      () => unlinkButton.removeEventListener("click", handleUnlink, true)
    )

    // Add quick-pick chips for the template's :url Liquid variables.
    panel.querySelector(".lexxy-liquid-url-picks")?.remove()
    const { urls } = getLiquidConfig(editorElement)
    if (urls?.length) {
      const picks = document.createElement("div")
      picks.className = "lexxy-liquid-url-picks"
      picks.setAttribute("data-lexxy-extension", "")
      for (const urlVar of urls) {
        const chip = document.createElement("button")
        chip.type = "button"
        chip.className = "lexxy-liquid-url-pick"
        chip.textContent = urlVar
        chip.addEventListener("click", (event) => {
          event.preventDefault()
          event.stopPropagation()
          input.value = `{{ ${urlVar} }}`
          const editor = editorElement.editor
          if (editor) applyLiquidLink(editor, `{{ ${urlVar} }}`)
          dropdown.close?.()
        })
        picks.appendChild(chip)
      }
      panel.appendChild(picks)
      this.#cleanups.push(() => picks.remove())
    }
  }

  dispose() {
    this.#cleanupListeners()
  }

  #cleanupListeners() {
    while (this.#cleanups.length) {
      this.#cleanups.pop()()
    }
  }
}
