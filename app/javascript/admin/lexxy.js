import { configure } from "lexxy"
import { lexxyLabels } from "admin/lexxy/config"
import { LiquidLinkExtension } from "admin/lexxy/liquid_link_extension"
import { LiquidBlocksExtension } from "admin/lexxy/liquid_blocks_extension"
import { LiquidControlExtension } from "admin/lexxy/liquid_control_extension"
import { LiquidFoldExtension } from "admin/lexxy/liquid_fold_extension"
import { LiquidSyntaxHighlightExtension } from "admin/lexxy/liquid_syntax_highlight_extension"

const allowedTypes = ["image/png", "image/jpeg", "image/gif", "image/webp"]
const maxImageSize = 5 * 1024 * 1024

configure({
  global: {
    extensions: [
      LiquidLinkExtension,
      LiquidBlocksExtension,
      LiquidControlExtension,
      LiquidFoldExtension,
      LiquidSyntaxHighlightExtension
    ]
  },
  default: {
    attachments: true,
    permittedAttachmentTypes: allowedTypes,
    toolbar: { upload: "image" },
    tables: true,
    remoteImages: false,
    liquidLinks: false,
    liquidBlocks: false,
    liquidSyntaxHighlight: false
  },
  mail_template: {
    attachments: true,
    permittedAttachmentTypes: allowedTypes,
    toolbar: { upload: "image" },
    codeBlocks: false,
    inlineCode: false,
    remoteImages: false,
    tables: true,
    liquidLinks: true,
    liquidBlocks: true,
    liquidSyntaxHighlight: true
  },
  newsletter_template: {
    attachments: true,
    permittedAttachmentTypes: allowedTypes,
    toolbar: { upload: "image" },
    codeBlocks: false,
    inlineCode: false,
    remoteImages: false,
    tables: true,
    liquidLinks: true,
    liquidBlocks: true,
    liquidSyntaxHighlight: true
  },
  newsletter_block: {
    attachments: true,
    permittedAttachmentTypes: allowedTypes,
    toolbar: { upload: "image" },
    tables: true,
    remoteImages: false,
    liquidLinks: true,
    liquidBlocks: true,
    liquidSyntaxHighlight: true
  }
})

// Lexical binds meta/ctrl+U to underline before our listeners. The toolbar
// button is hidden; block the shortcut only while the editor has focus.
document.addEventListener(
  "keydown",
  (event) => {
    if (event.key !== "u" && event.key !== "U") return
    if (event.altKey || event.shiftKey) return
    if (!(event.metaKey || event.ctrlKey)) return
    if (!event.target.closest?.("lexxy-editor")) return

    event.preventDefault()
    event.stopPropagation()
  },
  true
)

document.addEventListener("lexxy:file-accept", (event) => {
  const file = event.detail?.file
  if (!file) return

  if (file.size > maxImageSize) {
    event.preventDefault()
    alert(document.body.dataset.lexxyFileTooLargeAlert)
  } else if (!allowedTypes.includes(file.type)) {
    event.preventDefault()
    alert(document.body.dataset.lexxyInvalidFileAlert)
  }
})

const labelAttributes = ["title", "placeholder", "aria-label"]
const chromeSelector = [
  "lexxy-toolbar",
  "lexxy-table-tools",
  "lexxy-attachment-toolbar",
  "dialog",
  ".lexxy-caption-editor"
].join(",")
const countLabels = [
  [/^(\d+) row$/, /^(\d+) rows$/, "__row_one", "__row_other"],
  [/^(\d+) column$/, /^(\d+) columns$/, "__column_one", "__column_other"]
]

function translated(labels, text) {
  if (labels[text]) return labels[text]

  for (const [one, other, oneKey, otherKey] of countLabels) {
    const single = text.match(one)
    if (single && labels[oneKey]) return `${single[1]} ${labels[oneKey]}`

    const plural = text.match(other)
    if (plural && labels[otherKey]) return `${plural[1]} ${labels[otherKey]}`
  }

  return null
}

function localizeNode(root, labels) {
  root.querySelectorAll(labelAttributes.map((name) => `[${name}]`).join(",")).forEach((element) => {
    labelAttributes.forEach((name) => {
      const value = element.getAttribute(name)
      const next = value && translated(labels, value)
      if (next) element.setAttribute(name, next)
    })
  })

  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT)
  let node = walker.nextNode()
  while (node) {
    const trimmed = node.nodeValue.trim()
    const next = translated(labels, trimmed)
    if (next) node.nodeValue = node.nodeValue.replace(trimmed, next)
    node = walker.nextNode()
  }
}

function localizeLexxy(editor) {
  const labels = lexxyLabels()
  if (!Object.keys(labels).length) return

  editor.querySelectorAll(chromeSelector).forEach((root) => localizeNode(root, labels))
}

function watchLexxy(editor) {
  if (editor.dataset.lexxyLocalized) return
  editor.dataset.lexxyLocalized = "true"

  localizeLexxy(editor)
  new MutationObserver(() => localizeLexxy(editor)).observe(editor, {
    childList: true,
    subtree: true
  })
}

document.addEventListener("lexxy:editor-initialized", (event) => {
  watchLexxy(event.target)
})

document.querySelectorAll("lexxy-editor").forEach(watchLexxy)
