const configCache = new WeakMap()

export function getLiquidConfig(editorElement) {
  if (!editorElement) return { validPaths: [], outputVariables: [], collections: {}, urls: [] }
  if (configCache.has(editorElement)) return configCache.get(editorElement)

  let parsed = { validPaths: [], outputVariables: [], collections: {}, urls: [] }
  const raw = editorElement.dataset?.liquidConfig
  if (raw) {
    try {
      parsed = { ...parsed, ...JSON.parse(raw) }
    } catch {
      // Ignore malformed config JSON and fall back to empty catalog.
    }
  }
  configCache.set(editorElement, parsed)
  return parsed
}

let labelsCache = null

export function lexxyLabels() {
  if (!labelsCache) {
    try {
      labelsCache = JSON.parse(document.body?.dataset?.lexxyLabels || "{}")
    } catch {
      labelsCache = {}
    }
  }
  return labelsCache
}

export function lexxyLabel(englishText) {
  return lexxyLabels()[englishText] || englishText
}

export const STANDARD_LIQUID_TAGS = new Set([
  "if",
  "elsif",
  "else",
  "endif",
  "unless",
  "endunless",
  "case",
  "when",
  "endcase",
  "for",
  "endfor",
  "assign",
  "capture",
  "endcapture",
  "break",
  "continue",
  "cycle",
  "comment",
  "endcomment",
  "raw",
  "endraw",
  "liquid",
  "echo",
  "increment",
  "decrement"
])

export const KNOWN_LIQUID_TAGS = new Set([
  ...STANDARD_LIQUID_TAGS,
  "button",
  "endbutton",
  "highlight",
  "endhighlight",
  "lowlight",
  "endlowlight",
  "content",
  "endcontent"
])

export const LIQUID_LITERALS = new Set(["true", "false", "nil", "null", "empty", "blank"])

export const LIQUID_CONTROL_KEYWORDS = new Set([
  "and",
  "or",
  "not",
  "contains",
  "in",
  "limit",
  "offset",
  "reversed",
  "with",
  "as"
])

export const LIQUID_KEYWORDS = new Set([...LIQUID_LITERALS, ...LIQUID_CONTROL_KEYWORDS])

export const FORLOOP_FIELDS = new Set([
  "index",
  "index0",
  "rindex",
  "rindex0",
  "first",
  "last",
  "length"
])

export const ICONS = {
  blocks: `<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect width="18" height="18" x="3" y="3" rx="2"/><path d="M8 12h8"/><path d="M12 8v8"/></svg>`,
  variable: `<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 3H7a2 2 0 0 0-2 2v5a2 2 0 0 1-2 2 2 2 0 0 1 2 2v5c0 1.1.9 2 2 2h1"/><path d="M16 21h1a2 2 0 0 0 2-2v-5c0-1.1.9-2 2-2a2 2 0 0 1-2-2V5a2 2 0 0 0-2-2h-1"/></svg>`,
  link: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/></svg>`,
  trash: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 6h18"/><path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6"/><path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2"/></svg>`,
  swap: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m16 3 4 4-4 4"/><path d="M20 7H4"/><path d="m8 21-4-4 4-4"/><path d="M4 17h16"/></svg>`,
  unwrap: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 14 4 9l5-5"/><path d="M20 20v-7a4 4 0 0 0-4-4H4"/></svg>`
}
