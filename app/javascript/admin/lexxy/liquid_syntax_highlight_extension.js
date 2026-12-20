import { Extension, Lexical } from "lexxy"
import {
  FORLOOP_FIELDS,
  ICONS,
  KNOWN_LIQUID_TAGS,
  LIQUID_CONTROL_KEYWORDS,
  LIQUID_KEYWORDS,
  LIQUID_LITERALS,
  getLiquidConfig,
  lexxyLabel
} from "admin/lexxy/config"

const { $getRoot, $getSelection, $isRangeSelection } = Lexical

const BLOCK_SELECTOR = "p, li, h1, h2, h3, h4, blockquote, td, th, liquid-button"
const LIQUID_EXPR_TOKEN_RE =
  /"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|==|!=|>=|<=|\.\.|[|:,=<>()[\]]|(?<!\w)-\d+(?:\.\d+)?\b|\b\d+(?:\.\d+)?\b|[a-zA-Z_][\w.]*/g
const HIGHLIGHT_KEYS = [
  "liquid-delim",
  "liquid-keyword",
  "liquid-var",
  "liquid-literal",
  "liquid-error"
]
const supportsCssHighlights = typeof CSS !== "undefined" && "highlights" in CSS

// Shared registry across all <lexxy-editor> instances on the page so
// multi-language forms never overwrite each other's CSS.highlights.
const editorHighlights = new Map()

function emptyBuckets() {
  return {
    "liquid-delim": [],
    "liquid-keyword": [],
    "liquid-var": [],
    "liquid-literal": [],
    "liquid-error": []
  }
}

function syncGlobalHighlights() {
  if (!supportsCssHighlights) return

  const merged = emptyBuckets()

  for (const [el, entry] of editorHighlights) {
    if (!el.isConnected) {
      editorHighlights.delete(el)
      continue
    }
    for (const key of HIGHLIGHT_KEYS) {
      merged[key].push(...entry[key])
    }
  }

  for (const key of HIGHLIGHT_KEYS) {
    CSS.highlights.set(key, new Highlight(...merged[key]))
  }
}

function collectTextNodes(blockEl) {
  const nodes = []
  let text = ""
  const walker = document.createTreeWalker(blockEl, NodeFilter.SHOW_TEXT)
  let node = walker.nextNode()
  while (node) {
    const start = text.length
    const val = node.nodeValue || ""
    text += val
    nodes.push({ node, start, end: text.length })
    node = walker.nextNode()
  }
  return { nodes, text }
}

function buildRange(nodes, startOffset, endOffset) {
  let startNode = null
  let startPos = 0
  let endNode = null
  let endPos = 0

  for (const entry of nodes) {
    if (!startNode && startOffset >= entry.start && startOffset <= entry.end) {
      startNode = entry.node
      startPos = startOffset - entry.start
    }
    if (endOffset >= entry.start && endOffset <= entry.end) {
      endNode = entry.node
      endPos = endOffset - entry.start
      break
    }
  }

  if (!startNode || !endNode) return null
  const range = document.createRange()
  range.setStart(startNode, startPos)
  range.setEnd(endNode, endPos)
  return range
}

function extractLocalScope(fullText, collections, validPaths) {
  const localPaths = new Set()
  const assignedCollections = new Map()

  // Track `{% assign x = ... %}` (object aliases, collection aliases, and literal values)
  // so `{{ x }}`, `{{ x.name }}`, and `{% for item in x %}` resolve without false warnings.
  const assignRe = /\{%-?\s*assign\s+([a-zA-Z_]\w*)\s*=\s*(?:([a-zA-Z_][\w.]*))?/g
  let match = assignRe.exec(fullText)
  while (match) {
    const [, varName, sourceExpr] = match
    localPaths.add(varName)
    localPaths.add(`${varName}.size`)
    localPaths.add(`${varName}.first`)
    localPaths.add(`${varName}.last`)
    if (sourceExpr) {
      if (collections[sourceExpr]) {
        assignedCollections.set(varName, collections[sourceExpr])
      }
      const prefix = `${sourceExpr}.`
      for (const path of validPaths) {
        if (path.startsWith(prefix)) {
          localPaths.add(`${varName}.${path.slice(prefix.length)}`)
        }
      }
    }
    match = assignRe.exec(fullText)
  }

  const captureRe = /\{%-?\s*capture\s+([a-zA-Z_]\w*)\s*-?%\}/g
  match = captureRe.exec(fullText)
  while (match) {
    const [, varName] = match
    localPaths.add(varName)
    localPaths.add(`${varName}.size`)
    match = captureRe.exec(fullText)
  }

  const forRe = /\{%-?\s*for\s+([a-zA-Z_]\w*)\s+in\s+([a-zA-Z_][\w.]*)/g
  match = forRe.exec(fullText)
  while (match) {
    const [, itemVar, collectionExpr] = match
    localPaths.add(itemVar)
    const itemFields = collections[collectionExpr] || assignedCollections.get(collectionExpr)
    if (itemFields) {
      for (const field of itemFields) {
        localPaths.add(`${itemVar}.${field}`)
      }
    }
    match = forRe.exec(fullText)
  }

  for (const field of FORLOOP_FIELDS) {
    localPaths.add(`forloop.${field}`)
  }

  return localPaths
}

function isKnownPath(path, validSet, localSet) {
  if (validSet.has(path) || localSet.has(path)) return true
  const root = path.split(".")[0]
  // Unknown loop collection (e.g. from custom assign): allow any property on local var
  // only if the collection had no registered schema.
  if (localSet.has(root) && !Array.from(localSet).some((p) => p.startsWith(`${root}.`))) {
    return true
  }
  return false
}

function pushRange(buckets, key, nodes, start, end, allowSyntax = true) {
  if (!allowSyntax && key !== "liquid-error") return
  const range = buildRange(nodes, start, end)
  if (range) buckets[key].push(range)
}

function tokenizeExpression({
  slice,
  baseOffset,
  nodes,
  buckets,
  allowSyntax,
  validateVariable,
  addUnknownVar,
  mode = "output"
}) {
  LIQUID_EXPR_TOKEN_RE.lastIndex = 0
  let expectFilter = false
  let seenPipe = false
  let expectForTarget = mode === "for"
  let expectForCollection = false
  let expectAssignTarget = mode === "assign"

  let match = LIQUID_EXPR_TOKEN_RE.exec(slice)
  while (match) {
    const raw = match[0]
    const tokStart = baseOffset + match.index
    const tokEnd = tokStart + raw.length
    const first = raw[0]

    if (first === '"' || first === "'") {
      pushRange(buckets, "liquid-literal", nodes, tokStart, tokEnd, allowSyntax)
      expectFilter = false
    } else if (raw === "|") {
      pushRange(buckets, "liquid-delim", nodes, tokStart, tokEnd, allowSyntax)
      expectFilter = true
      seenPipe = true
      expectForCollection = false
    } else if (/^(?:==|!=|>=|<=|\.\.|[:,=<>()[\]])$/.test(raw)) {
      pushRange(buckets, "liquid-delim", nodes, tokStart, tokEnd, allowSyntax)
      expectFilter = false
    } else if (/^-?\d/.test(raw)) {
      pushRange(buckets, "liquid-literal", nodes, tokStart, tokEnd, allowSyntax)
      expectFilter = false
    } else {
      const nextChar = slice.slice(match.index + raw.length).match(/^\s*(:)/)
      if (expectFilter) {
        pushRange(buckets, "liquid-keyword", nodes, tokStart, tokEnd, allowSyntax)
        expectFilter = false
      } else if (nextChar) {
        pushRange(buckets, "liquid-keyword", nodes, tokStart, tokEnd, allowSyntax)
      } else if (LIQUID_LITERALS.has(raw)) {
        pushRange(buckets, "liquid-literal", nodes, tokStart, tokEnd, allowSyntax)
      } else if (LIQUID_CONTROL_KEYWORDS.has(raw)) {
        pushRange(buckets, "liquid-keyword", nodes, tokStart, tokEnd, allowSyntax)
        if (mode === "for" && raw === "in") {
          expectForTarget = false
          expectForCollection = true
        }
      } else if (expectForTarget) {
        pushRange(buckets, "liquid-var", nodes, tokStart, tokEnd, allowSyntax)
        expectForTarget = false
      } else if (expectAssignTarget) {
        pushRange(buckets, "liquid-var", nodes, tokStart, tokEnd, allowSyntax)
        expectAssignTarget = false
      } else {
        const shouldValidate =
          !seenPipe &&
          ((mode === "output" && !LIQUID_KEYWORDS.has(raw)) ||
            mode === "condition" ||
            (mode === "for" && expectForCollection))

        if (shouldValidate && !validateVariable(raw)) {
          pushRange(buckets, "liquid-error", nodes, tokStart, tokEnd, true)
          addUnknownVar(raw)
        } else {
          pushRange(buckets, "liquid-var", nodes, tokStart, tokEnd, allowSyntax)
        }
        if (mode === "for" && expectForCollection) expectForCollection = false
      }
    }

    match = LIQUID_EXPR_TOKEN_RE.exec(slice)
  }
}

function scanEditor(editorElement, config) {
  const content = editorElement.querySelector(".lexxy-editor__content")
  const buckets = emptyBuckets()
  if (!content) return { buckets, messages: [] }

  const validSet = new Set(config.validPaths || [])
  const hasCatalog = validSet.size > 0
  const collections = config.collections || {}
  const localSet = extractLocalScope(
    content.textContent || "",
    collections,
    config.validPaths || []
  )

  const messages = []
  const seenMessages = new Set()

  const addMessage = (msg) => {
    if (seenMessages.has(msg)) return
    seenMessages.add(msg)
    messages.push(msg)
  }

  const validateVariable = (path) => !hasCatalog || isKnownPath(path, validSet, localSet)
  const addUnknownVar = (path) => addMessage(`${lexxyLabel("Unknown variable")}: ${path}`)

  const blocks = content.querySelectorAll(BLOCK_SELECTOR)
  for (const block of blocks) {
    // Skip nested blocks that will be scanned via their own leaf block elements
    // (e.g. a <td> containing <p>).
    if (block.matches("td, th, blockquote, li") && block.querySelector("p")) continue

    const { nodes, text } = collectTextNodes(block)
    if (!text.includes("{{") && !text.includes("{%")) continue

    // Keep white button text legible on green <liquid-button> backgrounds while still
    // flagging unknown variables or unclosed tags.
    const allowSyntax = block.tagName !== "LIQUID-BUTTON"

    const tokenRe = /(\{\{[\s\S]*?\}\}|\{%[\s\S]*?%\}|\{\{[\s\S]*$|\{%[\s\S]*$)/g
    let match = tokenRe.exec(text)
    while (match) {
      const token = match[0]
      const start = match.index
      const end = start + token.length

      if (token.startsWith("{{")) {
        if (!token.endsWith("}}")) {
          pushRange(buckets, "liquid-error", nodes, start, end, true)
          addMessage(lexxyLabel("Unclosed Liquid variable"))
        } else {
          const openLen = token.startsWith("{{-") ? 3 : 2
          const closeLen = token.endsWith("-}}") ? 3 : 2
          const bodyStart = start + openLen
          const bodyEnd = end - closeLen
          // Valid {{ ... }} outputs stay visually unstyled so their real typography
          // matches the email preview; only errors (unknown vars / unclosed tags) highlight.
          tokenizeExpression({
            slice: text.slice(bodyStart, bodyEnd),
            baseOffset: bodyStart,
            nodes,
            buckets,
            allowSyntax: false,
            validateVariable,
            addUnknownVar,
            mode: "output"
          })
        }
      } else if (token.startsWith("{%")) {
        if (!token.endsWith("%}")) {
          pushRange(buckets, "liquid-error", nodes, start, end, true)
          addMessage(lexxyLabel("Unclosed Liquid tag"))
        } else {
          const openLen = token.startsWith("{%-") ? 3 : 2
          const closeLen = token.endsWith("-%}") ? 3 : 2
          const bodyStart = start + openLen
          const bodyEnd = end - closeLen
          const body = text.slice(bodyStart, bodyEnd)
          const tagMatch = body.match(/^(\s*)([a-zA-Z_]\w*)([\s\S]*)$/)
          const tagName = tagMatch?.[2]

          if (!tagName || !KNOWN_LIQUID_TAGS.has(tagName)) {
            pushRange(buckets, "liquid-error", nodes, start, end, true)
            addMessage(`${lexxyLabel("Unknown tag")}: ${tagName || body.trim()}`)
          } else {
            pushRange(buckets, "liquid-delim", nodes, start, start + openLen, allowSyntax)
            pushRange(buckets, "liquid-delim", nodes, end - closeLen, end, allowSyntax)

            const tagStart = bodyStart + tagMatch[1].length
            const tagEnd = tagStart + tagName.length
            pushRange(buckets, "liquid-keyword", nodes, tagStart, tagEnd, allowSyntax)

            if (
              tagName !== "comment" &&
              tagName !== "endcomment" &&
              tagName !== "raw" &&
              tagName !== "endraw"
            ) {
              let mode = "tag"
              if (
                tagName === "if" ||
                tagName === "elsif" ||
                tagName === "unless" ||
                tagName === "case"
              ) {
                mode = "condition"
              } else if (tagName === "for") {
                mode = "for"
              } else if (tagName === "assign") {
                mode = "assign"
              }

              tokenizeExpression({
                slice: tagMatch[3],
                baseOffset: tagEnd,
                nodes,
                buckets,
                allowSyntax,
                validateVariable,
                addUnknownVar,
                mode
              })
            }
          }
        }
      }

      match = tokenRe.exec(text)
    }
  }

  return { buckets, messages }
}

function isCursorInsideLiquidTag(editor) {
  return editor.getEditorState().read(() => {
    const selection = $getSelection()
    if (!$isRangeSelection(selection)) return false

    const node = selection.anchor.getNode()
    const text = node.getTextContent().slice(0, selection.anchor.offset)
    const lastOpen = text.lastIndexOf("{%")
    const lastClose = text.lastIndexOf("%}")
    return lastOpen > lastClose
  })
}

export class LiquidSyntaxHighlightExtension extends Extension {
  #warningEl = null
  #rafId = null

  get enabled() {
    return Boolean(this.editorConfig.get("liquidSyntaxHighlight"))
  }

  get lexicalExtension() {
    const editorElement = this.editorElement
    const config = getLiquidConfig(editorElement)

    return this.defineExtension({
      name: "csa-admin/liquid-syntax-highlight",
      register: (editor) => {
        // Remove any stale warning left over from a Turbo cache restore.
        const staleWarning = editorElement.nextElementSibling
        if (staleWarning?.classList.contains("lexxy-liquid-warning")) {
          staleWarning.remove()
        }

        let lastText = null
        let scannedRoot = null

        const schedule = () => {
          if (this.#rafId) cancelAnimationFrame(this.#rafId)
          this.#rafId = requestAnimationFrame(() => {
            this.#rafId = null
            scannedRoot = editor.getRootElement()
            const { buckets, messages } = scanEditor(editorElement, config)
            editorHighlights.set(editorElement, buckets)
            syncGlobalHighlights()
            this.#updateWarning(messages)
          })
        }

        const unregisterRoot = editor.registerRootListener((rootElement) => {
          if (rootElement && rootElement !== scannedRoot) schedule()
        })

        const unregisterUpdate = editor.registerUpdateListener(
          ({ dirtyElements, dirtyLeaves, editorState }) => {
            const rootElement = editor.getRootElement()
            const text = editorState.read(() => $getRoot().getTextContent())
            if (
              rootElement === scannedRoot &&
              dirtyElements.size === 0 &&
              dirtyLeaves.size === 0 &&
              text === lastText
            ) {
              return
            }
            lastText = text
            schedule()
          }
        )
        schedule()

        return () => {
          unregisterRoot()
          unregisterUpdate()
          if (this.#rafId) cancelAnimationFrame(this.#rafId)
          editorHighlights.delete(editorElement)
          syncGlobalHighlights()
          this.#removeWarning()
        }
      }
    })
  }

  initializeToolbar(lexxyToolbar) {
    lexxyToolbar.querySelector(".lexxy-liquid-variables-dropdown")?.remove()
    const editorElement = this.editorElement
    const { outputVariables } = getLiquidConfig(editorElement)
    const variables = outputVariables || []
    if (!variables.length) return

    const dropdown = document.createElement("lexxy-toolbar-dropdown")
    dropdown.className = "lexxy-editor__toolbar-dropdown lexxy-liquid-variables-dropdown"

    const trigger = document.createElement("button")
    trigger.type = "button"
    trigger.setAttribute("data-dropdown-trigger", "")
    trigger.className = "lexxy-editor__toolbar-button"
    trigger.title = lexxyLabel("Insert variable")
    trigger.setAttribute("aria-haspopup", "menu")
    trigger.setAttribute("aria-expanded", "false")
    trigger.innerHTML = ICONS.variable

    const panel = document.createElement("div")
    panel.setAttribute("data-dropdown-panel", "")
    panel.setAttribute("role", "menu")
    panel.className = "lexxy-liquid-dropdown-menu lexxy-liquid-variables-menu"
    panel.hidden = true

    const searchInput = document.createElement("input")
    searchInput.type = "search"
    searchInput.className = "input lexxy-liquid-variables-menu__search"
    searchInput.placeholder = lexxyLabel("Filter variables…")
    searchInput.setAttribute("autocomplete", "off")
    searchInput.addEventListener("click", (event) => event.stopPropagation())
    searchInput.addEventListener("keydown", (event) => event.stopPropagation())

    const list = document.createElement("div")
    list.className = "lexxy-liquid-variables-menu__list"

    const renderList = (query = "") => {
      list.replaceChildren()
      const q = query.trim().toLowerCase()
      const matches = q ? variables.filter((v) => v.toLowerCase().includes(q)) : variables

      for (const varPath of matches) {
        const btn = document.createElement("button")
        btn.type = "button"
        btn.setAttribute("role", "menuitem")
        btn.className = "lexxy-liquid-dropdown-menu__item lexxy-liquid-dropdown-menu__item--code"
        btn.textContent = varPath
        btn.addEventListener("click", (event) => {
          event.preventDefault()
          const editor = editorElement.editor
          if (editor) {
            const insideTag = isCursorInsideLiquidTag(editor)
            const insertion = insideTag ? varPath : `{{ ${varPath} }}`
            editor.update(() => {
              const selection = $getSelection()
              if ($isRangeSelection(selection)) {
                selection.insertText(insertion)
              } else {
                const root = Lexical.$getRoot()
                let target = root.getLastChild()
                if (!target) {
                  target = Lexical.$createParagraphNode()
                  root.append(target)
                }
                target.selectEnd?.()
                const nextSelection = $getSelection()
                if ($isRangeSelection(nextSelection)) {
                  nextSelection.insertText(insertion)
                }
              }
            })
            editor.focus()
          }
          dropdown.close?.()
        })
        list.appendChild(btn)
      }
    }

    searchInput.addEventListener("input", () => renderList(searchInput.value))
    trigger.addEventListener("click", () => {
      searchInput.value = ""
      renderList("")
      requestAnimationFrame(() => searchInput.focus())
    })

    renderList("")
    panel.appendChild(searchInput)
    panel.appendChild(list)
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
    if (this.#rafId) cancelAnimationFrame(this.#rafId)
    editorHighlights.delete(this.editorElement)
    syncGlobalHighlights()
    this.#removeWarning()
  }

  #updateWarning(messages) {
    if (!messages.length) {
      if (this.#warningEl) this.#warningEl.hidden = true
      return
    }

    if (!this.#warningEl) {
      this.#warningEl = document.createElement("p")
      this.#warningEl.className = "lexxy-liquid-warning"
      this.#warningEl.setAttribute("role", "status")
      this.editorElement.insertAdjacentElement("afterend", this.#warningEl)
    }
    this.#warningEl.textContent = messages.slice(0, 3).join(" · ")
    this.#warningEl.hidden = false
  }

  #removeWarning() {
    this.#warningEl?.remove()
    this.#warningEl = null
  }
}
