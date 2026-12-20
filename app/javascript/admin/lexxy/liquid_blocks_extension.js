import { Extension, Lexical } from "lexxy"
import { ICONS, getLiquidConfig, lexxyLabel } from "admin/lexxy/config"
import { LiquidBlockTools } from "admin/lexxy/liquid_block_tools"

const {
  ElementNode,
  $createParagraphNode,
  $createTextNode,
  $getRoot,
  $getSelection,
  $isElementNode,
  $isParagraphNode,
  $isRangeSelection,
  $isRootNode,
  COMMAND_PRIORITY_HIGH,
  KEY_BACKSPACE_COMMAND,
  KEY_ENTER_COMMAND
} = Lexical

export class ButtonBlockNode extends ElementNode {
  __url

  static getType() {
    return "liquid_button"
  }

  static clone(node) {
    return new ButtonBlockNode(node.__url, node.__key)
  }

  constructor(url = "member.page_url", key) {
    super(key)
    this.__url = url
  }

  getUrl() {
    return this.getLatest().__url
  }

  setUrl(url) {
    const writable = this.getWritable()
    writable.__url = url
  }

  isInline() {
    return false
  }

  canBeEmpty() {
    return true
  }

  insertNewAfter() {
    const paragraph = $createParagraphNode()
    this.insertAfter(paragraph)
    paragraph.selectStart()
    return paragraph
  }

  collapseAtStart() {
    if (this.getTextContent().trim() === "") {
      const paragraph = $createParagraphNode()
      this.replace(paragraph)
      paragraph.selectStart()
      return true
    }
    return false
  }

  createDOM() {
    const el = document.createElement("liquid-button")
    el.setAttribute("data-url", this.__url || "")
    return el
  }

  updateDOM(prevNode, dom) {
    if (prevNode.__url !== this.__url) {
      dom.setAttribute("data-url", this.__url || "")
    }
    return false
  }

  exportDOM() {
    const el = document.createElement("liquid-button")
    el.setAttribute("data-url", this.__url || "")
    return { element: el }
  }

  static importDOM() {
    return {
      "liquid-button": (domNode) => ({
        conversion: () => ({
          node: $createButtonBlockNode(domNode.getAttribute("data-url") ?? "")
        }),
        priority: 2
      })
    }
  }

  exportJSON() {
    return {
      ...super.exportJSON(),
      type: "liquid_button",
      url: this.__url,
      version: 1
    }
  }

  static importJSON(serializedNode) {
    return $createButtonBlockNode(serializedNode.url)
  }
}

export class HighlightBlockNode extends ElementNode {
  static getType() {
    return "liquid_highlight"
  }

  static clone(node) {
    return new HighlightBlockNode(node.__key)
  }

  isInline() {
    return false
  }

  canBeEmpty() {
    return true
  }

  isShadowRoot() {
    return true
  }

  createDOM() {
    return document.createElement("liquid-highlight")
  }

  updateDOM() {
    return false
  }

  exportDOM() {
    return { element: document.createElement("liquid-highlight") }
  }

  static importDOM() {
    return {
      "liquid-highlight": () => ({
        conversion: () => ({ node: $createHighlightBlockNode() }),
        priority: 2
      })
    }
  }

  exportJSON() {
    return { ...super.exportJSON(), type: "liquid_highlight", version: 1 }
  }

  static importJSON() {
    return $createHighlightBlockNode()
  }
}

export class LowlightBlockNode extends ElementNode {
  static getType() {
    return "liquid_lowlight"
  }

  static clone(node) {
    return new LowlightBlockNode(node.__key)
  }

  isInline() {
    return false
  }

  canBeEmpty() {
    return true
  }

  isShadowRoot() {
    return true
  }

  createDOM() {
    return document.createElement("liquid-lowlight")
  }

  updateDOM() {
    return false
  }

  exportDOM() {
    return { element: document.createElement("liquid-lowlight") }
  }

  static importDOM() {
    return {
      "liquid-lowlight": () => ({
        conversion: () => ({ node: $createLowlightBlockNode() }),
        priority: 2
      })
    }
  }

  exportJSON() {
    return { ...super.exportJSON(), type: "liquid_lowlight", version: 1 }
  }

  static importJSON() {
    return $createLowlightBlockNode()
  }
}

export function $createButtonBlockNode(url = "member.page_url") {
  return new ButtonBlockNode(url)
}

export function $isButtonBlockNode(node) {
  return node instanceof ButtonBlockNode
}

export function $createHighlightBlockNode() {
  return new HighlightBlockNode()
}

export function $isHighlightBlockNode(node) {
  return node instanceof HighlightBlockNode
}

export function $createLowlightBlockNode() {
  return new LowlightBlockNode()
}

export function $isLowlightBlockNode(node) {
  return node instanceof LowlightBlockNode
}

function isContainerBlock(node) {
  return $isHighlightBlockNode(node) || $isLowlightBlockNode(node)
}

function liftOutOfParagraph(node) {
  const parent = node.getParent()
  if (!$isParagraphNode(parent)) return false

  const nextSiblings = []
  let cursor = node.getNextSibling()
  while (cursor) {
    nextSiblings.push(cursor)
    cursor = cursor.getNextSibling()
  }

  parent.insertAfter(node)

  if (nextSiblings.length > 0) {
    const trailing = $createParagraphNode()
    for (const sibling of nextSiblings) {
      trailing.append(sibling)
    }
    if (trailing.getTextContent().trim() !== "") {
      node.insertAfter(trailing)
    }
  }

  if (parent.getChildrenSize() === 0) {
    parent.remove()
  }
  return true
}

function findContainerAncestor(node) {
  let current = node
  while (current) {
    if (isContainerBlock(current)) return current
    current = current.getParent()
  }
  return null
}

function insertTopLevelBlock(editor, buildNode) {
  editor.update(() => {
    const selection = $getSelection()
    const block = buildNode()
    let anchor = null

    if ($isRangeSelection(selection)) {
      let current = selection.anchor.getNode()
      while (current && !$isRootNode(current.getParent())) {
        current = current.getParent()
      }
      anchor = current
    }

    if (anchor && !$isRootNode(anchor)) {
      if ($isParagraphNode(anchor) && anchor.getTextContent().trim() === "") {
        anchor.replace(block)
      } else {
        anchor.insertAfter(block)
      }
    } else {
      $getRoot().append(block)
    }

    block.selectEnd()
  })
  editor.focus()
}

export class LiquidBlocksExtension extends Extension {
  #blockTools = null

  get enabled() {
    return Boolean(this.editorConfig.get("liquidBlocks"))
  }

  get allowedElements() {
    return [
      { tag: "liquid-button", attributes: ["data-url"] },
      "liquid-highlight",
      "liquid-lowlight"
    ]
  }

  get lexicalExtension() {
    const editorElement = this.editorElement

    return this.defineExtension({
      name: "csa-admin/liquid-blocks",
      nodes: [ButtonBlockNode, HighlightBlockNode, LowlightBlockNode],
      register: (editor) => {
        this.#blockTools?.dispose()
        this.#blockTools = new LiquidBlockTools(editorElement, editor)

        // Keep ButtonBlockNode top-level (never inside <p>), inline-text only,
        // and free of nested link nodes (which would produce <a><a> in emails).
        const unregisterButtonTransform = editor.registerNodeTransform(ButtonBlockNode, (node) => {
          if (liftOutOfParagraph(node)) return
          for (const child of node.getChildren()) {
            const type = child.getType()
            if (type === "link" || type === "autolink" || type === "liquid_link") {
              for (const grandChild of child.getChildren()) {
                child.insertBefore(grandChild)
              }
              child.remove()
            } else if ($isElementNode(child) && !child.isInline()) {
              const text = child.getTextContent()
              if (text) child.replace($createTextNode(text))
              else child.remove()
            }
          }
        })

        // Keep container blocks out of <p> and ensure at least one editable child paragraph.
        const normalizeContainer = (container) => {
          if (liftOutOfParagraph(container)) return
          if (container.getChildrenSize() === 0) {
            container.append($createParagraphNode())
          }
        }
        const unregisterHighlightTransform = editor.registerNodeTransform(
          HighlightBlockNode,
          normalizeContainer
        )
        const unregisterLowlightTransform = editor.registerNodeTransform(
          LowlightBlockNode,
          normalizeContainer
        )

        // Press Enter on an empty trailing paragraph inside a container block to exit it.
        const unregisterEnter = editor.registerCommand(
          KEY_ENTER_COMMAND,
          (event) => {
            const selection = $getSelection()
            if (!$isRangeSelection(selection) || !selection.isCollapsed()) return false

            const anchorNode = selection.anchor.getNode()
            const container = findContainerAncestor(anchorNode)
            if (!container) return false

            const paragraph = $isParagraphNode(anchorNode) ? anchorNode : anchorNode.getParent()
            if (!$isParagraphNode(paragraph) || paragraph.getParent() !== container) return false

            if (
              paragraph.getTextContent().trim() === "" &&
              paragraph.getNextSibling() === null &&
              container.getChildrenSize() > 1
            ) {
              event?.preventDefault()
              const outside = $createParagraphNode()
              paragraph.remove()
              container.insertAfter(outside)
              outside.selectStart()
              return true
            }
            return false
          },
          COMMAND_PRIORITY_HIGH
        )

        // Press Backspace inside an empty single-paragraph container block to remove it.
        const unregisterBackspace = editor.registerCommand(
          KEY_BACKSPACE_COMMAND,
          (event) => {
            const selection = $getSelection()
            if (!$isRangeSelection(selection) || !selection.isCollapsed()) return false
            if (selection.anchor.offset !== 0) return false

            const anchorNode = selection.anchor.getNode()
            const container = findContainerAncestor(anchorNode)
            if (!container) return false

            const paragraph = $isParagraphNode(anchorNode) ? anchorNode : anchorNode.getParent()
            if (!$isParagraphNode(paragraph) || paragraph.getParent() !== container) return false

            if (container.getChildrenSize() === 1 && paragraph.getTextContent() === "") {
              event?.preventDefault()
              const outside = $createParagraphNode()
              container.replace(outside)
              outside.selectStart()
              return true
            }
            return false
          },
          COMMAND_PRIORITY_HIGH
        )

        return () => {
          unregisterButtonTransform()
          unregisterHighlightTransform()
          unregisterLowlightTransform()
          unregisterEnter()
          unregisterBackspace()
          this.#blockTools?.dispose()
          this.#blockTools = null
        }
      }
    })
  }

  initializeToolbar(lexxyToolbar) {
    lexxyToolbar.querySelector(".lexxy-liquid-blocks-dropdown")?.remove()
    const editorElement = this.editorElement
    const { urls } = getLiquidConfig(editorElement)
    const defaultUrl = urls?.[0] || "member.page_url"

    const dropdown = document.createElement("lexxy-toolbar-dropdown")
    dropdown.className = "lexxy-editor__toolbar-dropdown lexxy-liquid-blocks-dropdown"

    const trigger = document.createElement("button")
    trigger.type = "button"
    trigger.setAttribute("data-dropdown-trigger", "")
    trigger.className = "lexxy-editor__toolbar-button"
    trigger.title = lexxyLabel("Insert block")
    trigger.setAttribute("aria-haspopup", "menu")
    trigger.setAttribute("aria-expanded", "false")
    trigger.innerHTML = ICONS.blocks

    const panel = document.createElement("div")
    panel.setAttribute("data-dropdown-panel", "")
    panel.setAttribute("role", "menu")
    panel.className = "lexxy-liquid-dropdown-menu"
    panel.hidden = true

    const items = [
      {
        label: lexxyLabel("Button"),
        action: () =>
          insertTopLevelBlock(editorElement.editor, () => {
            const btn = $createButtonBlockNode(defaultUrl)
            btn.append($createTextNode(lexxyLabel("Button")))
            return btn
          })
      },
      {
        label: lexxyLabel("Highlight"),
        action: () =>
          insertTopLevelBlock(editorElement.editor, () => {
            const node = $createHighlightBlockNode()
            node.append($createParagraphNode())
            return node
          })
      },
      {
        label: lexxyLabel("Lowlight"),
        action: () =>
          insertTopLevelBlock(editorElement.editor, () => {
            const node = $createLowlightBlockNode()
            node.append($createParagraphNode())
            return node
          })
      }
    ]

    for (const item of items) {
      const btn = document.createElement("button")
      btn.type = "button"
      btn.setAttribute("role", "menuitem")
      btn.className = "lexxy-liquid-dropdown-menu__item"
      btn.textContent = item.label
      btn.addEventListener("click", (event) => {
        event.preventDefault()
        item.action()
        dropdown.close?.()
      })
      panel.appendChild(btn)
    }

    dropdown.appendChild(trigger)
    dropdown.appendChild(panel)

    const undoButton = lexxyToolbar.querySelector('button[name="undo"]')
    if (undoButton) {
      lexxyToolbar.insertBefore(dropdown, undoButton)
    } else {
      lexxyToolbar.appendChild(dropdown)
    }
  }

  dispose() {
    this.#blockTools?.dispose()
    this.#blockTools = null
  }
}
