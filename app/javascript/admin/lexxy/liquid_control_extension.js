import { Extension, Lexical } from "lexxy"

const { TextNode, $createTextNode, $getSelection, $isRangeSelection, $isTextNode } = Lexical

const EXACT_CONTROL_TAG_RE = /^\{%-?(?:[^%]|%(?!\}))*?-?%\}$/
const CLOSED_CONTROL_TAG_RE = /\{%-?(?:[^%]|%(?!\}))*?-?%\}/g

export class LiquidControlNode extends TextNode {
  static getType() {
    return "liquid_control"
  }

  static clone(node) {
    return new LiquidControlNode(node.__text, node.__key)
  }

  constructor(text = "", key) {
    super(text, key)
    this.__format = 0
    this.__style = ""
  }

  canHaveFormat() {
    return false
  }

  canInsertTextBefore() {
    return false
  }

  canInsertTextAfter() {
    return false
  }

  setFormat() {
    const writable = this.getWritable()
    writable.__format = 0
    return writable
  }

  setStyle() {
    const writable = this.getWritable()
    writable.__style = ""
    return writable
  }

  createDOM(config) {
    const dom = super.createDOM(config)
    dom.classList.add("lexxy-liquid-control")
    dom.setAttribute("spellcheck", "false")
    return dom
  }

  updateDOM(prevNode, dom, config) {
    const updated = super.updateDOM(prevNode, dom, config)
    if (!updated) {
      dom.classList.add("lexxy-liquid-control")
      dom.setAttribute("spellcheck", "false")
    }
    return updated
  }

  exportDOM() {
    return { element: document.createTextNode(this.getTextContent()) }
  }

  exportJSON() {
    return {
      ...super.exportJSON(),
      format: 0,
      style: "",
      type: "liquid_control",
      version: 1
    }
  }

  static importJSON(serializedNode) {
    return $createLiquidControlNode(serializedNode.text)
  }
}

export function $createLiquidControlNode(text = "") {
  return new LiquidControlNode(text)
}

export function $isLiquidControlNode(node) {
  return node instanceof LiquidControlNode
}

function splitIntoPieces(text) {
  CLOSED_CONTROL_TAG_RE.lastIndex = 0
  const pieces = []
  let pos = 0
  let match = CLOSED_CONTROL_TAG_RE.exec(text)

  while (match) {
    if (match.index > pos) {
      pieces.push({
        kind: "text",
        text: text.slice(pos, match.index),
        start: pos,
        end: match.index
      })
    }
    const end = match.index + match[0].length
    pieces.push({ kind: "control", text: match[0], start: match.index, end })
    pos = end
    match = CLOSED_CONTROL_TAG_RE.exec(text)
  }

  if (pos < text.length) {
    pieces.push({ kind: "text", text: text.slice(pos), start: pos, end: text.length })
  }

  return pieces
}

function mapOffsetToNewNodes(offset, entries) {
  for (const entry of entries) {
    if (offset >= entry.start && offset <= entry.end) {
      return { key: entry.node.getKey(), offset: offset - entry.start }
    }
  }
  const last = entries[entries.length - 1]
  return last ? { key: last.node.getKey(), offset: last.node.getTextContentSize() } : null
}

function capturePoint(selection, targetKeys) {
  if (!$isRangeSelection(selection)) return null

  const mapPoint = (point) => {
    if (point.type !== "text") return null
    const info = targetKeys.get(point.key)
    if (!info) return null
    return info.base + point.offset
  }

  const anchorGlobal = mapPoint(selection.anchor)
  const focusGlobal = mapPoint(selection.focus)
  if (anchorGlobal === null && focusGlobal === null) return null

  return { selection, anchorGlobal, focusGlobal }
}

function restoreSelection(captured, entries) {
  if (!captured || !entries.length) return

  const { selection, anchorGlobal, focusGlobal } = captured
  if (anchorGlobal !== null) {
    const mapped = mapOffsetToNewNodes(anchorGlobal, entries)
    if (mapped) selection.anchor.set(mapped.key, mapped.offset, "text")
  }
  if (focusGlobal !== null) {
    const mapped = mapOffsetToNewNodes(focusGlobal, entries)
    if (mapped) selection.focus.set(mapped.key, mapped.offset, "text")
  }
}

function replaceSingleNodeWithPieces(node, format, style) {
  const text = node.getTextContent()
  const pieces = splitIntoPieces(text)
  if (!pieces.some((p) => p.kind === "control")) return false

  const targetKeys = new Map([[node.getKey(), { base: 0 }]])
  const captured = capturePoint($getSelection(), targetKeys)

  const entries = []
  for (const piece of pieces) {
    let created
    if (piece.kind === "control") {
      created = $createLiquidControlNode(piece.text)
    } else {
      created = $createTextNode(piece.text)
      if (format) created.setFormat(format)
      if (style) created.setStyle(style)
    }
    node.insertBefore(created)
    entries.push({ node: created, start: piece.start, end: piece.end })
  }

  node.remove()
  restoreSelection(captured, entries)
  return true
}

function mergeSplitTagAcrossSiblings(startNode) {
  const startText = startNode.getTextContent()
  const openIdx = startText.lastIndexOf("{%")
  if (openIdx < 0) return false
  if (startText.indexOf("%}", openIdx + 2) >= 0) return false

  const chain = [startNode]
  let combinedAfterOpen = startText.slice(openIdx)
  let closeInEndNode = -1
  let cursor = startNode.getNextSibling()

  while (cursor && $isTextNode(cursor) && !$isLiquidControlNode(cursor)) {
    const nextText = cursor.getTextContent()
    const idxClose = nextText.indexOf("%}")
    const idxOpen = nextText.indexOf("{%")

    if (idxOpen >= 0 && (idxClose < 0 || idxOpen < idxClose)) return false

    chain.push(cursor)
    if (idxClose >= 0) {
      combinedAfterOpen += nextText.slice(0, idxClose + 2)
      closeInEndNode = idxClose + 2
      break
    }

    combinedAfterOpen += nextText
    cursor = cursor.getNextSibling()
  }

  if (closeInEndNode < 0 || !EXACT_CONTROL_TAG_RE.test(combinedAfterOpen)) return false

  const targetKeys = new Map()
  let totalOffset = 0
  for (const n of chain) {
    targetKeys.set(n.getKey(), { base: totalOffset })
    totalOffset += n.getTextContentSize()
  }
  const captured = capturePoint($getSelection(), targetKeys)

  const endNode = chain[chain.length - 1]
  const prefixText = startText.slice(0, openIdx)
  const suffixText = endNode.getTextContent().slice(closeInEndNode)

  const entries = []
  let pos = 0

  if (prefixText.length > 0) {
    const prefixNode = $createTextNode(prefixText)
    if (startNode.getFormat()) prefixNode.setFormat(startNode.getFormat())
    if (startNode.getStyle()) prefixNode.setStyle(startNode.getStyle())
    startNode.insertBefore(prefixNode)
    entries.push({ node: prefixNode, start: pos, end: pos + prefixText.length })
    pos += prefixText.length
  }

  const controlNode = $createLiquidControlNode(combinedAfterOpen)
  startNode.insertBefore(controlNode)
  entries.push({ node: controlNode, start: pos, end: pos + combinedAfterOpen.length })
  pos += combinedAfterOpen.length

  if (suffixText.length > 0) {
    const suffixNode = $createTextNode(suffixText)
    if (endNode.getFormat()) suffixNode.setFormat(endNode.getFormat())
    if (endNode.getStyle()) suffixNode.setStyle(endNode.getStyle())
    startNode.insertBefore(suffixNode)
    entries.push({ node: suffixNode, start: pos, end: pos + suffixText.length })
  }

  for (const n of chain) {
    n.remove()
  }

  restoreSelection(captured, entries)
  return true
}

export class LiquidControlExtension extends Extension {
  get enabled() {
    return Boolean(this.editorConfig.get("liquidSyntaxHighlight"))
  }

  get lexicalExtension() {
    return this.defineExtension({
      name: "csa-admin/liquid-control",
      nodes: [LiquidControlNode],
      register: (editor) => {
        const unregisterText = editor.registerNodeTransform(TextNode, (node) => {
          if ($isLiquidControlNode(node)) return
          const text = node.getTextContent()
          if (!text.includes("{%")) return

          CLOSED_CONTROL_TAG_RE.lastIndex = 0
          if (CLOSED_CONTROL_TAG_RE.test(text)) {
            replaceSingleNodeWithPieces(node, node.getFormat(), node.getStyle())
            return
          }

          mergeSplitTagAcrossSiblings(node)
        })

        const unregisterControl = editor.registerNodeTransform(LiquidControlNode, (node) => {
          if (node.getFormat() !== 0) {
            node.getWritable().__format = 0
          }
          if (node.getStyle() !== "") {
            node.getWritable().__style = ""
          }

          const text = node.getTextContent()
          if (EXACT_CONTROL_TAG_RE.test(text)) return

          CLOSED_CONTROL_TAG_RE.lastIndex = 0
          if (CLOSED_CONTROL_TAG_RE.test(text)) {
            replaceSingleNodeWithPieces(node, 0, "")
            return
          }

          const targetKeys = new Map([[node.getKey(), { base: 0 }]])
          const captured = capturePoint($getSelection(), targetKeys)
          const plain = $createTextNode(text)
          node.replace(plain)
          restoreSelection(captured, [{ node: plain, start: 0, end: text.length }])
        })

        return () => {
          unregisterText()
          unregisterControl()
        }
      }
    })
  }
}
