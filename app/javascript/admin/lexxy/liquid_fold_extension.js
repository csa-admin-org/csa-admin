import { Extension, Lexical } from "lexxy"
import { $isLiquidControlNode } from "admin/lexxy/liquid_control_extension"

const { $getRoot, $getSelection, $isElementNode, $isRangeSelection, $isTextNode } = Lexical

const OPEN_TAG_RE = /^\{%-?\s*(if|unless|for|case)(?=\s)[\s\S]*?-?%\}$/
const CLOSE_TAG_RE = /^\{%-?\s*(endif|endunless|endfor|endcase)\s*-?%\}$/
const MATCHING_CLOSE = {
  if: "endif",
  unless: "endunless",
  for: "endfor",
  case: "endcase"
}

function standaloneControlTag(node) {
  if (!$isElementNode(node)) return null

  const children = node.getChildren()
  if (children.length === 0) return null

  let controlNode = null
  for (const child of children) {
    if ($isLiquidControlNode(child)) {
      if (controlNode) return null
      controlNode = child
    } else if ($isTextNode(child)) {
      if (child.getTextContent().trim() !== "") return null
    } else {
      return null
    }
  }
  if (!controlNode) return null

  const text = controlNode.getTextContent()
  const openMatch = text.match(OPEN_TAG_RE)
  if (openMatch) return { kind: "open", tag: openMatch[1] }

  const closeMatch = text.match(CLOSE_TAG_RE)
  if (closeMatch) return { kind: "close", tag: closeMatch[1] }

  return null
}

function collectMatchedBlocks(container, blocks) {
  if (!$isElementNode(container)) return

  const children = container.getChildren()
  const stack = []

  for (let i = 0; i < children.length; i += 1) {
    const child = children[i]
    const info = standaloneControlTag(child)

    if (info?.kind === "open") {
      stack.push({
        index: i,
        key: child.getKey(),
        expectedClose: MATCHING_CLOSE[info.tag]
      })
    } else if (info?.kind === "close") {
      let matchIdx = -1
      for (let j = stack.length - 1; j >= 0; j -= 1) {
        if (stack[j].expectedClose === info.tag) {
          matchIdx = j
          break
        }
      }
      if (matchIdx >= 0) {
        const opener = stack[matchIdx]
        stack.length = matchIdx
        const hiddenKeys = []
        for (let k = opener.index + 1; k <= i; k += 1) {
          hiddenKeys.push(children[k].getKey())
        }
        blocks.push({ openerKey: opener.key, hiddenKeys })
      }
    } else if ($isElementNode(child)) {
      collectMatchedBlocks(child, blocks)
    }
  }
}

function collectSelectionAncestorKeys() {
  const selection = $getSelection()
  if (!$isRangeSelection(selection)) return null

  const keys = new Set()
  for (const point of [selection.anchor, selection.focus]) {
    let current = point.getNode()
    while (current) {
      keys.add(current.getKey())
      current = current.getParent()
    }
  }
  return keys
}

function isFoldToggleHit(event, block) {
  if (event.target !== block) return false

  const control = block.querySelector(".lexxy-liquid-control")
  if (!control) return false

  const blockRect = block.getBoundingClientRect()
  const rects = control.getClientRects()
  const firstRect = rects[0] || control.getBoundingClientRect()
  const lastRect = rects[rects.length - 1] || firstRect
  const isRtl = getComputedStyle(block).direction === "rtl"
  const { clientX: x, clientY: y } = event

  const onFirstLine = y >= Math.min(blockRect.top, firstRect.top) - 4 && y <= firstRect.bottom + 4
  const inChevron = isRtl
    ? onFirstLine && x >= firstRect.right - 2 && x <= blockRect.right + 4
    : onFirstLine && x >= blockRect.left - 4 && x <= firstRect.left + 2
  if (inChevron) return true

  if (block.dataset.liquidFold === "collapsed") {
    const onLastLine = y >= lastRect.top - 4 && y <= lastRect.bottom + 4
    const afterStyle = getComputedStyle(block, "::after")
    const pillWidth =
      (parseFloat(afterStyle.width) || 24) + (parseFloat(afterStyle.marginInlineStart) || 6) + 12
    const inPill = isRtl
      ? onLastLine && x <= lastRect.left + 2 && x >= lastRect.left - Math.max(pillWidth, 38)
      : onLastLine && x >= lastRect.right - 2 && x <= lastRect.right + Math.max(pillWidth, 38)
    if (inPill) return true
  }

  return false
}

function clearFoldAttributes(rootElement) {
  if (!rootElement) return

  for (const el of rootElement.querySelectorAll("[data-liquid-fold]")) {
    el.removeAttribute("data-liquid-fold")
    el.removeAttribute("data-liquid-fold-key")
  }
  for (const el of rootElement.querySelectorAll("[data-liquid-fold-hidden]")) {
    el.removeAttribute("data-liquid-fold-hidden")
  }
}

export class LiquidFoldExtension extends Extension {
  #collapsedKeys = new Set()
  #rootElement = null

  get enabled() {
    return Boolean(this.editorConfig.get("liquidSyntaxHighlight"))
  }

  get lexicalExtension() {
    return this.defineExtension({
      name: "csa-admin/liquid-fold",
      register: (editor) => {
        let blocksByOpener = new Map()
        let handledMousedownBlock = null

        const reconcile = (rootElement, { autoExpandSelection = false } = {}) => {
          if (!rootElement) return

          const blocks = []
          let selectionAncestorKeys = null

          editor.getEditorState().read(() => {
            collectMatchedBlocks($getRoot(), blocks)
            if (autoExpandSelection) {
              selectionAncestorKeys = collectSelectionAncestorKeys()
            }
          })

          const nextBlocksByOpener = new Map()
          for (const block of blocks) {
            nextBlocksByOpener.set(block.openerKey, block)
          }
          blocksByOpener = nextBlocksByOpener

          for (const key of this.#collapsedKeys) {
            if (!nextBlocksByOpener.has(key)) {
              this.#collapsedKeys.delete(key)
            }
          }

          if (selectionAncestorKeys && this.#collapsedKeys.size > 0) {
            for (const block of blocks) {
              if (!this.#collapsedKeys.has(block.openerKey)) continue
              if (block.hiddenKeys.some((k) => selectionAncestorKeys.has(k))) {
                this.#collapsedKeys.delete(block.openerKey)
              }
            }
          }

          const openerMap = new Map()
          const hiddenEls = new Set()

          for (const block of blocks) {
            const openerEl = editor.getElementByKey(block.openerKey)
            if (!openerEl) continue

            const collapsed = this.#collapsedKeys.has(block.openerKey)
            openerMap.set(openerEl, { key: block.openerKey, collapsed })
            if (collapsed) {
              for (const hiddenKey of block.hiddenKeys) {
                const hiddenEl = editor.getElementByKey(hiddenKey)
                if (hiddenEl) hiddenEls.add(hiddenEl)
              }
            }
          }

          for (const el of rootElement.querySelectorAll("[data-liquid-fold]")) {
            if (!openerMap.has(el)) {
              el.removeAttribute("data-liquid-fold")
              el.removeAttribute("data-liquid-fold-key")
            }
          }

          for (const [el, { key, collapsed }] of openerMap) {
            const nextState = collapsed ? "collapsed" : "expanded"
            if (el.getAttribute("data-liquid-fold") !== nextState) {
              el.setAttribute("data-liquid-fold", nextState)
            }
            if (el.getAttribute("data-liquid-fold-key") !== key) {
              el.setAttribute("data-liquid-fold-key", key)
            }
          }

          for (const el of rootElement.querySelectorAll("[data-liquid-fold-hidden]")) {
            if (!hiddenEls.has(el)) {
              el.removeAttribute("data-liquid-fold-hidden")
            }
          }

          for (const el of hiddenEls) {
            if (el.getAttribute("data-liquid-fold-hidden") !== "true") {
              el.setAttribute("data-liquid-fold-hidden", "true")
            }
          }
        }

        const clearSelectionIfHidden = (rootElement, blockMeta) => {
          const domSelection = window.getSelection()
          if (!domSelection || domSelection.rangeCount === 0) return

          const { anchorNode, focusNode } = domSelection
          const hiddenEls = blockMeta.hiddenKeys
            .map((key) => editor.getElementByKey(key))
            .filter(Boolean)
          const insideHidden = hiddenEls.some(
            (el) => (anchorNode && el.contains(anchorNode)) || (focusNode && el.contains(focusNode))
          )
          if (insideHidden) {
            domSelection.removeAllRanges()
            if (rootElement.contains(document.activeElement)) {
              rootElement.blur()
            }
          }
        }

        const onMouseDown = (event) => {
          if (event.button !== 0) return

          const rootElement = this.#rootElement
          if (!rootElement) return

          const block = event.target?.closest?.("[data-liquid-fold]")
          if (!block || !rootElement.contains(block)) return
          if (!isFoldToggleHit(event, block)) return

          const key = block.dataset.liquidFoldKey
          if (!key || !blocksByOpener.has(key)) return

          event.preventDefault()
          event.stopPropagation()
          handledMousedownBlock = block

          if (this.#collapsedKeys.has(key)) {
            this.#collapsedKeys.delete(key)
          } else {
            clearSelectionIfHidden(rootElement, blocksByOpener.get(key))
            this.#collapsedKeys.add(key)
          }

          reconcile(rootElement, { autoExpandSelection: false })
        }

        const onClick = (event) => {
          if (handledMousedownBlock && event.target === handledMousedownBlock) {
            event.preventDefault()
            event.stopPropagation()
          }
          handledMousedownBlock = null
        }

        const attachRoot = (rootElement) => {
          if (this.#rootElement === rootElement) return
          if (this.#rootElement) {
            this.#rootElement.removeEventListener("mousedown", onMouseDown, true)
            this.#rootElement.removeEventListener("click", onClick, true)
          }
          this.#rootElement = rootElement
          if (rootElement) {
            rootElement.addEventListener("mousedown", onMouseDown, true)
            rootElement.addEventListener("click", onClick, true)
            reconcile(rootElement)
          }
        }

        const onBeforeCache = () => {
          this.#collapsedKeys.clear()
          clearFoldAttributes(this.#rootElement)
        }
        document.addEventListener("turbo:before-cache", onBeforeCache)

        const unregisterRoot = editor.registerRootListener((rootElement) => {
          attachRoot(rootElement)
        })

        const unregisterUpdate = editor.registerUpdateListener(() => {
          if (this.#rootElement) {
            reconcile(this.#rootElement, { autoExpandSelection: true })
          }
        })

        attachRoot(editor.getRootElement())

        return () => {
          document.removeEventListener("turbo:before-cache", onBeforeCache)
          unregisterRoot()
          unregisterUpdate()
          clearFoldAttributes(this.#rootElement)
          attachRoot(null)
          this.#collapsedKeys.clear()
        }
      }
    })
  }
}
