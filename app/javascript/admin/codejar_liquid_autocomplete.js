let autocompleteSeq = 0

function filterVariables(variables, prefix) {
  const query = prefix.toLowerCase()
  if (!query) return variables

  const startsWith = []
  const includes = []
  for (const variable of variables) {
    const lower = variable.toLowerCase()
    if (lower.startsWith(query)) {
      startsWith.push(variable)
    } else if (lower.includes(query)) {
      includes.push(variable)
    }
  }
  return [...startsWith, ...includes]
}

function makeContext(
  caretOffset,
  prefix,
  { plain = false, needsLeadingSpace = false, autoCloseOutput = false } = {}
) {
  return {
    plain,
    prefix,
    replaceStart: caretOffset - prefix.length,
    caretOffset,
    needsLeadingSpace,
    autoCloseOutput
  }
}

function matchFilterArg(inside, manual) {
  const pipeIdx = inside.lastIndexOf("|")
  if (pipeIdx === -1) return null

  const tail = inside.slice(pipeIdx + 1)
  const match = tail.match(/^\s*[a-zA-Z_]\w*\s*:(?:[^,"']*,)*\s*([a-zA-Z_][\w.]*)?$/)
  if (!match) return null

  const prefix = match[1] || ""
  if (!manual && !prefix) return null
  return prefix
}

function matchConditionPrefix(inside) {
  const kwMatch = inside.match(/^\s*(?:if|unless|elsif|case)\s+([\s\S]*)$/)
  if (!kwMatch) return null

  const expr = kwMatch[1]
  if (expr === "") return ""

  const single = expr.match(/^([a-zA-Z_][\w.]*)$/)
  if (single) return single[1]

  const afterOp = expr.match(
    /(?:(?:^|\s)(?:and|or|not|contains)\s+|(?:==|!=|>=|<=|>|<)\s+)([a-zA-Z_][\w.]*)?$/
  )
  return afterOp ? afterOp[1] || "" : null
}

function trailingIdentifier(text) {
  return text.match(/(?:^|[^\w.])([a-zA-Z_][\w.]*)$/)?.[1] || ""
}

function hasClosingOutputOnLine(after) {
  const line = after.split("\n", 1)[0]
  const closeIdx = line.indexOf("}}")
  if (closeIdx === -1) return false

  const openOut = line.indexOf("{{")
  const openTag = line.indexOf("{%")
  if (openOut !== -1 && openOut < closeIdx) return false
  if (openTag !== -1 && openTag < closeIdx) return false
  return true
}

function detectAutocompleteContext(code, caretOffset, manual = false) {
  const before = code.slice(0, caretOffset)
  const lastOpenOut = before.lastIndexOf("{{")
  const lastCloseOut = before.lastIndexOf("}}")
  const lastOpenTag = before.lastIndexOf("{%")
  const lastCloseTag = before.lastIndexOf("%}")

  const inOutput = lastOpenOut > lastCloseOut && lastOpenOut > lastOpenTag
  const inTag = lastOpenTag > lastCloseTag && lastOpenTag > lastOpenOut

  if (inOutput) {
    const openLen = before.startsWith("{{-", lastOpenOut) ? 3 : 2
    const inside = before.slice(lastOpenOut + openLen)

    const outputMatch = inside.match(/^(\s*)([a-zA-Z_][\w.]*)?$/)
    if (outputMatch) {
      return makeContext(caretOffset, outputMatch[2] || "", {
        needsLeadingSpace: outputMatch[1].length === 0,
        autoCloseOutput: true
      })
    }

    const filterPrefix = matchFilterArg(inside, manual)
    if (filterPrefix !== null) return makeContext(caretOffset, filterPrefix)
    if (manual) return makeContext(caretOffset, trailingIdentifier(inside))
    return null
  }

  if (inTag) {
    const openLen = before.startsWith("{%-", lastOpenTag) ? 3 : 2
    const inside = before.slice(lastOpenTag + openLen)

    const conditionPrefix = matchConditionPrefix(inside)
    if (conditionPrefix !== null) return makeContext(caretOffset, conditionPrefix)

    const assignMatch = inside.match(/^\s*assign\s+[a-zA-Z_]\w*\s*=\s*([\s\S]*)$/)
    if (assignMatch) {
      const rhs = assignMatch[1]
      const direct = rhs.match(/^([a-zA-Z_][\w.]*)?$/)
      if (direct) return makeContext(caretOffset, direct[1] || "")

      const filterPrefix = matchFilterArg(rhs, manual)
      if (filterPrefix !== null) return makeContext(caretOffset, filterPrefix)
    }

    const forMatch = inside.match(/^\s*for\s+[a-zA-Z_]\w*\s+in\s+([a-zA-Z_][\w.]*)?$/)
    if (forMatch) return makeContext(caretOffset, forMatch[1] || "")

    if (manual) return makeContext(caretOffset, trailingIdentifier(inside))
    return null
  }

  if (manual) return makeContext(caretOffset, "", { plain: true })
  return null
}

function getCaretRect(editDiv) {
  const selection = editDiv.getRootNode().getSelection?.()
  if (selection && selection.rangeCount > 0) {
    const range = selection.getRangeAt(0).cloneRange()
    if (editDiv.contains(range.startContainer)) {
      let rect = range.getClientRects()[0] || range.getBoundingClientRect()
      if (rect && (rect.width > 0 || rect.height > 0 || rect.top > 0 || rect.left > 0)) {
        return rect
      }
      if (range.startContainer.nodeType === Node.TEXT_NODE && range.startOffset > 0) {
        range.setStart(range.startContainer, range.startOffset - 1)
        rect = range.getClientRects()[0] || range.getBoundingClientRect()
        if (rect && (rect.width > 0 || rect.height > 0)) {
          return {
            top: rect.top,
            bottom: rect.bottom,
            left: rect.right,
            right: rect.right,
            width: 0,
            height: rect.height
          }
        }
      }
    }
  }

  const editorRect = editDiv.getBoundingClientRect()
  return {
    top: editorRect.top + 12,
    bottom: editorRect.top + 32,
    left: editorRect.left + 56,
    right: editorRect.left + 56,
    width: 0,
    height: 20
  }
}

const NAVIGATION_KEYS = new Set(["ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown"])

const IGNORED_KEYUP_KEYS = new Set([
  "Escape",
  "ArrowUp",
  "ArrowDown",
  ...NAVIGATION_KEYS,
  "Enter",
  "Tab",
  "Shift",
  "Control",
  "Meta",
  "Alt"
])

export function attachLiquidAutocomplete({ editDiv, container, jar, variables }) {
  const menuId = `codejar-autocomplete-${++autocompleteSeq}`
  const menu = document.createElement("div")
  menu.id = menuId
  menu.className = "codejar-autocomplete"
  menu.setAttribute("role", "listbox")
  menu.hidden = true
  container.appendChild(menu)

  editDiv.setAttribute("aria-autocomplete", "list")
  editDiv.setAttribute("aria-controls", menuId)
  editDiv.setAttribute("aria-expanded", "false")

  let isOpen = false
  let activeIndex = 0
  let currentMatches = []
  let currentContext = null
  let suppressNextSpaceKeyup = false

  const close = () => {
    if (!isOpen) return
    isOpen = false
    currentMatches = []
    currentContext = null
    activeIndex = 0
    menu.hidden = true
    menu.replaceChildren()
    editDiv.setAttribute("aria-expanded", "false")
    editDiv.removeAttribute("aria-activedescendant")
  }

  const positionMenu = () => {
    const caret = getCaretRect(editDiv)
    const margin = 8
    const gap = 4

    const menuRect = menu.getBoundingClientRect()
    const maxLeft = window.innerWidth - menuRect.width - margin
    const left = Math.max(margin, Math.min(caret.left, maxLeft))

    let top = caret.bottom + gap
    if (
      top + menuRect.height > window.innerHeight - margin &&
      caret.top - menuRect.height - gap > margin
    ) {
      top = caret.top - menuRect.height - gap
    }

    menu.style.left = `${left}px`
    menu.style.top = `${top}px`
  }

  const updateActiveItem = () => {
    const items = menu.querySelectorAll(".codejar-autocomplete__item")
    items.forEach((item, index) => {
      const active = index === activeIndex
      item.classList.toggle("is-active", active)
      item.setAttribute("aria-selected", active ? "true" : "false")
      if (active) {
        editDiv.setAttribute("aria-activedescendant", item.id)
        item.scrollIntoView({ block: "nearest" })
      }
    })
  }

  const applySelection = (variable) => {
    if (!currentContext) return

    const ctx = currentContext
    const code = jar.toString()
    const before = code.slice(0, ctx.replaceStart)
    const after = code.slice(ctx.caretOffset)

    let inserted
    let restAfter = after

    if (ctx.plain) {
      inserted = `{{ ${variable} }}`
    } else if (ctx.autoCloseOutput) {
      const lead = ctx.needsLeadingSpace ? " " : ""
      const closeMatch = after.match(/^(\s*(-?\}\}))/)
      if (closeMatch) {
        inserted = `${lead}${variable} ${closeMatch[2]}`
        restAfter = after.slice(closeMatch[0].length)
      } else if (hasClosingOutputOnLine(after)) {
        inserted = `${lead}${variable}`
      } else {
        inserted = `${lead}${variable} }}`
      }
    } else {
      inserted = variable
    }

    const newCode = before + inserted + restAfter
    const newCaret = before.length + inserted.length

    close()
    jar.recordHistory()
    jar.updateCode(newCode)
    editDiv.focus()
    jar.restore({ start: newCaret, end: newCaret, dir: "->" })
    jar.recordHistory()
  }

  const render = (matches, context) => {
    if (!matches.length) {
      close()
      return
    }

    currentMatches = matches
    currentContext = context
    activeIndex = 0
    menu.replaceChildren()

    matches.forEach((variable, index) => {
      const item = document.createElement("button")
      item.type = "button"
      item.id = `${menuId}-option-${index}`
      item.className = "codejar-autocomplete__item"
      item.setAttribute("role", "option")
      item.setAttribute("tabindex", "-1")
      item.textContent = variable
      item.addEventListener("mousedown", (event) => {
        event.preventDefault()
        applySelection(variable)
      })
      item.addEventListener("mousemove", () => {
        if (activeIndex !== index) {
          activeIndex = index
          updateActiveItem()
        }
      })
      menu.appendChild(item)
    })

    isOpen = true
    menu.hidden = false
    editDiv.setAttribute("aria-expanded", "true")
    updateActiveItem()
    positionMenu()
  }

  const getCaretOffset = () => {
    try {
      const pos = jar.save()
      if (pos.start !== pos.end) return null
      return pos.start
    } catch {
      return null
    }
  }

  const refresh = (manual = false) => {
    const caretOffset = getCaretOffset()
    if (caretOffset === null) {
      close()
      return
    }

    const context = detectAutocompleteContext(jar.toString(), caretOffset, manual)
    if (!context) {
      close()
      return
    }

    const matches = filterVariables(variables, context.prefix)
    render(matches, context)
  }

  const onKeydown = (event) => {
    if (event.isComposing || event.keyCode === 229) return

    if (
      event.ctrlKey &&
      !event.metaKey &&
      !event.altKey &&
      (event.code === "Space" || event.key === " ")
    ) {
      event.preventDefault()
      event.stopPropagation()
      suppressNextSpaceKeyup = true
      refresh(true)
      return
    }

    if (!isOpen) return

    if (event.key === "ArrowDown") {
      event.preventDefault()
      event.stopPropagation()
      activeIndex = (activeIndex + 1) % currentMatches.length
      updateActiveItem()
    } else if (event.key === "ArrowUp") {
      event.preventDefault()
      event.stopPropagation()
      activeIndex = (activeIndex - 1 + currentMatches.length) % currentMatches.length
      updateActiveItem()
    } else if (event.key === "Enter" || event.key === "Tab") {
      event.preventDefault()
      event.stopPropagation()
      applySelection(currentMatches[activeIndex])
    } else if (event.key === "Escape") {
      event.preventDefault()
      event.stopPropagation()
      close()
    } else if (NAVIGATION_KEYS.has(event.key)) {
      close()
    }
  }

  const onKeyup = (event) => {
    if (suppressNextSpaceKeyup && (event.code === "Space" || event.key === " ")) {
      suppressNextSpaceKeyup = false
      return
    }
    if (event.isComposing || IGNORED_KEYUP_KEYS.has(event.key)) return
    refresh(false)
  }

  const onInput = (event) => {
    if (event.isComposing) return
    refresh(false)
  }

  const onBlur = () => {
    suppressNextSpaceKeyup = false
    close()
  }

  const onMenuMousedown = (event) => {
    event.preventDefault()
  }

  const onViewportChange = () => {
    if (isOpen) positionMenu()
  }

  menu.addEventListener("mousedown", onMenuMousedown)
  editDiv.addEventListener("keydown", onKeydown, true)
  editDiv.addEventListener("keyup", onKeyup)
  editDiv.addEventListener("input", onInput)
  editDiv.addEventListener("blur", onBlur)
  editDiv.addEventListener("click", close)
  window.addEventListener("scroll", onViewportChange, true)
  window.addEventListener("resize", onViewportChange)

  return {
    close,
    destroy() {
      close()
      menu.removeEventListener("mousedown", onMenuMousedown)
      editDiv.removeEventListener("keydown", onKeydown, true)
      editDiv.removeEventListener("keyup", onKeyup)
      editDiv.removeEventListener("input", onInput)
      editDiv.removeEventListener("blur", onBlur)
      editDiv.removeEventListener("click", close)
      window.removeEventListener("scroll", onViewportChange, true)
      window.removeEventListener("resize", onViewportChange)
      editDiv.removeAttribute("aria-autocomplete")
      editDiv.removeAttribute("aria-controls")
      editDiv.removeAttribute("aria-expanded")
      editDiv.removeAttribute("aria-activedescendant")
      menu.remove()
    }
  }
}
