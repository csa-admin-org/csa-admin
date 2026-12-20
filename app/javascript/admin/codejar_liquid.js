import { LIQUID_CONTROL_KEYWORDS, LIQUID_LITERALS, STANDARD_LIQUID_TAGS } from "admin/lexxy/config"
import { extractLocalScope, isKnownPath } from "admin/liquid_scope"

const EXPR_TOKEN_RE =
  /"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|==|!=|>=|<=|\.\.|(?<!\w)-\d+(?:\.\d+)?\b|\b\d+(?:\.\d+)?\b|[|:,=<>()[\]/+\-*]|[a-zA-Z_]\w*(?:\.[a-zA-Z_]\w*)*/g

const CONDITION_TAGS = new Set(["if", "elsif", "unless", "case", "when"])
const DECLARE_TAGS = new Set(["capture", "increment", "decrement"])

export function parseAllowedVariables(element) {
  const raw = element?.dataset?.liquidVariables
  if (!raw) return null

  try {
    const parsed = JSON.parse(raw)
    if (Array.isArray(parsed)) return parsed
  } catch {
    return null
  }
  return null
}

function escapeHtml(text) {
  return text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;")
}

function wrapToken(className, text) {
  return `<span class="token ${className}">${escapeHtml(text)}</span>`
}

function buildValidSet(allowedVariables) {
  const validSet = new Set(allowedVariables)
  for (const path of allowedVariables) {
    const parts = path.split(".")
    for (let i = 1; i < parts.length; i += 1) {
      validSet.add(parts.slice(0, i).join("."))
    }
  }
  return validSet
}

function splitTagDelimiters(token, openBase, closeBase) {
  const openLen = token.startsWith(`${openBase}-`) ? 3 : 2
  const closeLen = token.length >= openLen + 3 && token.endsWith(`-${closeBase}`) ? 3 : 2
  return {
    open: token.slice(0, openLen),
    body: token.slice(openLen, token.length - closeLen),
    close: token.slice(token.length - closeLen)
  }
}

function highlightExpression(slice, { mode, validateVariable }) {
  EXPR_TOKEN_RE.lastIndex = 0
  let html = ""
  let lastIndex = 0
  let expectFilter = false
  let expectBindingTarget = mode === "for" || mode === "assign" || mode === "declare"
  let expectForCollection = false

  let match = EXPR_TOKEN_RE.exec(slice)
  while (match) {
    const raw = match[0]
    if (match.index > lastIndex) {
      html += escapeHtml(slice.slice(lastIndex, match.index))
    }

    const first = raw[0]
    if (first === '"' || first === "'") {
      html += wrapToken("literal", raw)
      expectFilter = false
    } else if (raw === "|") {
      html += wrapToken("delimiter", raw)
      expectFilter = true
      expectForCollection = false
    } else if (/^-?\d/.test(raw)) {
      html += wrapToken("literal", raw)
      expectFilter = false
    } else if (/^[a-zA-Z_]/.test(raw)) {
      const rest = slice.slice(match.index + raw.length)
      const isNamedArg = /^\s*:/.test(rest)

      if (expectFilter) {
        html += wrapToken("filter", raw)
        expectFilter = false
      } else if (isNamedArg) {
        html += wrapToken("keyword", raw)
      } else if (LIQUID_LITERALS.has(raw)) {
        html += wrapToken("literal", raw)
      } else if (LIQUID_CONTROL_KEYWORDS.has(raw)) {
        html += wrapToken("keyword", raw)
        if (mode === "for" && raw === "in") {
          expectBindingTarget = false
          expectForCollection = true
        }
      } else if (expectBindingTarget) {
        html += wrapToken("object", raw)
        expectBindingTarget = false
      } else {
        const shouldValidate =
          mode === "output" ||
          mode === "condition" ||
          mode === "assign" ||
          (mode === "for" && expectForCollection)

        if (shouldValidate && !validateVariable(raw)) {
          html += wrapToken("liquid-error", raw)
        } else {
          html += wrapToken("object", raw)
        }
        if (mode === "for" && expectForCollection) expectForCollection = false
      }
    } else {
      html += wrapToken("delimiter", raw)
      expectFilter = false
    }

    lastIndex = match.index + raw.length
    match = EXPR_TOKEN_RE.exec(slice)
  }

  if (lastIndex < slice.length) {
    html += escapeHtml(slice.slice(lastIndex))
  }
  return html
}

function findTagEnd(code, start, closeDelim) {
  let quote = null
  for (let i = start + 2; i < code.length; i += 1) {
    const ch = code[i]
    if (quote) {
      if (ch === "\\" && i + 1 < code.length) {
        i += 1
      } else if (ch === quote) {
        quote = null
      }
      continue
    }

    if (ch === '"' || ch === "'") {
      quote = ch
      continue
    }

    if (code.startsWith(closeDelim, i)) {
      return { closed: true, end: i + closeDelim.length }
    }

    if (code.startsWith("{{", i) || code.startsWith("{%", i)) {
      return { closed: false, end: i }
    }
  }

  return { closed: false, end: code.length }
}

function unclosedSegmentEnd(code, start, limit) {
  const newline = code.indexOf("\n", start)
  if (newline !== -1 && newline < limit) return newline
  return limit
}

export function highlightLiquid(code, allowedVariables) {
  const validSet = buildValidSet(allowedVariables)
  const localScope = extractLocalScope(code, { validPaths: validSet })
  const validateVariable = (path) => isKnownPath(path, validSet, localScope)

  let html = ""
  let i = 0
  let rawBlock = null

  while (i < code.length) {
    if (rawBlock) {
      const endRe = rawBlock === "comment" ? /\{%-?\s*endcomment\s*-?%\}/ : /\{%-?\s*endraw\s*-?%\}/
      const endMatch = endRe.exec(code.slice(i))
      const renderBody = (text) =>
        rawBlock === "comment" ? wrapToken("comment", text) : escapeHtml(text)

      if (!endMatch) {
        html += renderBody(code.slice(i))
        break
      }
      if (endMatch.index > 0) {
        html += renderBody(code.slice(i, i + endMatch.index))
      }
      const { open, body, close } = splitTagDelimiters(endMatch[0], "{%", "%}")
      const bodyMatch = body.match(/^(\s*)(\S+)(\s*)$/)
      html +=
        wrapToken("delimiter", open) +
        (bodyMatch
          ? escapeHtml(bodyMatch[1]) +
            wrapToken("keyword liquid", bodyMatch[2]) +
            escapeHtml(bodyMatch[3])
          : wrapToken("keyword liquid", body)) +
        wrapToken("delimiter", close)
      i += endMatch.index + endMatch[0].length
      rawBlock = null
      continue
    }

    const nextMarker = /\{\{|\{%|\}\}|%\}/.exec(code.slice(i))
    if (!nextMarker) {
      html += escapeHtml(code.slice(i))
      break
    }

    if (nextMarker.index > 0) {
      html += escapeHtml(code.slice(i, i + nextMarker.index))
      i += nextMarker.index
    }

    const marker = nextMarker[0]
    if (marker === "}}" || marker === "%}") {
      html += wrapToken("liquid-error", marker)
      i += 2
      continue
    }

    if (marker === "{{") {
      const { closed, end } = findTagEnd(code, i, "}}")
      if (!closed) {
        const errEnd = unclosedSegmentEnd(code, i, end)
        html += wrapToken("liquid-error", code.slice(i, errEnd))
        i = errEnd
        continue
      }

      const { open, body, close } = splitTagDelimiters(code.slice(i, end), "{{", "}}")
      html +=
        wrapToken("delimiter", open) +
        highlightExpression(body, { mode: "output", validateVariable }) +
        wrapToken("delimiter", close)
      i = end
      continue
    }

    // Inline comment tag `{% # ... %}`: scan straight to `%}` without quote parsing.
    if (/^\{%-?\s*#/.test(code.slice(i))) {
      const closeIdx = code.indexOf("%}", i + 2)
      if (closeIdx === -1) {
        const errEnd = unclosedSegmentEnd(code, i, code.length)
        html += wrapToken("liquid-error", code.slice(i, errEnd))
        i = errEnd
        continue
      }
      const end = closeIdx + 2
      const { open, body, close } = splitTagDelimiters(code.slice(i, end), "{%", "%}")
      html +=
        wrapToken("delimiter", open) + wrapToken("comment", body) + wrapToken("delimiter", close)
      i = end
      continue
    }

    // Standard `{% ... %}` tag
    const { closed, end } = findTagEnd(code, i, "%}")
    if (!closed) {
      const errEnd = unclosedSegmentEnd(code, i, end)
      html += wrapToken("liquid-error", code.slice(i, errEnd))
      i = errEnd
      continue
    }

    const token = code.slice(i, end)
    const { open, body, close } = splitTagDelimiters(token, "{%", "%}")
    const tagMatch = body.match(/^(\s*)([a-zA-Z_]\w*)([\s\S]*)$/)
    const tagName = tagMatch?.[2]

    if (!tagName || !STANDARD_LIQUID_TAGS.has(tagName)) {
      html += wrapToken("liquid-error", token)
      i = end
      continue
    }

    const [, leadingSpace, , rest] = tagMatch
    let renderedRest = escapeHtml(rest)

    if (tagName === "comment" || tagName === "raw") {
      rawBlock = tagName
    } else if (CONDITION_TAGS.has(tagName)) {
      renderedRest = highlightExpression(rest, { mode: "condition", validateVariable })
    } else if (tagName === "for") {
      renderedRest = highlightExpression(rest, { mode: "for", validateVariable })
    } else if (tagName === "assign") {
      renderedRest = highlightExpression(rest, { mode: "assign", validateVariable })
    } else if (DECLARE_TAGS.has(tagName)) {
      renderedRest = highlightExpression(rest, { mode: "declare", validateVariable })
    } else if (tagName === "echo") {
      renderedRest = highlightExpression(rest, { mode: "output", validateVariable })
    }

    html +=
      wrapToken("delimiter", open) +
      escapeHtml(leadingSpace) +
      wrapToken("keyword liquid", tagName) +
      renderedRest +
      wrapToken("delimiter", close)
    i = end
  }

  return html
}
