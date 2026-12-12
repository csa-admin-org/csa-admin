import { Controller } from "@hotwired/stimulus"
import { hide } from "components/utils"
import { debounce } from "throttle-debounce"
import { CodeJar } from "codejar"
import { withLineNumbers } from "codejar-linenumbers"
import Prism from "prismjs"

window.Prism = Prism

import "prismjs/components/prism-yaml"
import "prismjs/components/prism-markup-templating"
import "prismjs/components/prism-liquid"

export default class extends Controller {
  static get targets() {
    return ["editor", "form"]
  }
  static get values() {
    return { previewPath: String }
  }

  initialize() {
    this.fetchPreview = debounce(500, this.fetchPreview.bind(this))
    this.previewRevision = 0
    this.editors = new Map()
    this.beforeCache = this.teardownEditors.bind(this)
    this.onMorph = this.onMorph.bind(this)
  }

  connect() {
    document.addEventListener("turbo:before-cache", this.beforeCache)
    document.addEventListener("turbo:morph", this.onMorph)
  }

  onMorph() {
    this.editorTargets.forEach((element) => {
      const editor = this.editors.get(element)
      if (!editor?.wrap?.isConnected) {
        this.editorTargetConnected(element)
      } else {
        this.syncEditorAttributes(element, editor)
      }
    })
  }

  editorTargetConnected(element) {
    this.teardownEditor(element)
    this.removeCachedWrappers(element)
    const wasRequired = element.required
    if (wasRequired) {
      element.required = false
    }
    hide(element)

    const editDiv = document.createElement("div")
    editDiv.className = "codejar-editor"
    if (wasRequired) editDiv.setAttribute("aria-required", "true")
    for (const attr of ["aria-invalid", "aria-describedby"]) {
      const value = element.getAttribute(attr)
      if (value) editDiv.setAttribute(attr, value)
    }

    const mode = element.dataset.mode || "markup"
    const languageClass = `language-${mode}`
    editDiv.classList.add(languageClass)

    if (element.dataset.maxHeight) {
      editDiv.style.maxHeight = element.dataset.maxHeight
    }

    element.parentNode.insertBefore(editDiv, element)

    const highlight = (editor) => {
      const code = editor.textContent
      const grammar = Prism.languages[mode] || Prism.languages.markup
      editor.innerHTML = Prism.highlight(code, grammar, mode)
    }

    const jar = CodeJar(
      editDiv,
      withLineNumbers(highlight, {
        width: "45px",
        backgroundColor: "transparent"
      }),
      {
        tab: "  ",
        indentOn: /[{([]$/,
        addClosing: true,
        history: true,
        catchTab: true,
        preserveIdent: true
      }
    )

    jar.updateCode(element.value)

    jar.onUpdate((code) => {
      element.value = code
      this.updatePreview()
    })

    this.editors.set(element, {
      jar,
      editDiv,
      wrap: editDiv.closest(".codejar-wrap") || editDiv,
      wasRequired
    })
  }

  syncEditorAttributes(element, editor) {
    if (element.required) editor.wasRequired = true
    if (editor.wasRequired) {
      element.required = false
      editor.editDiv.setAttribute("aria-required", "true")
    } else {
      editor.editDiv.removeAttribute("aria-required")
    }
    hide(element)
    for (const attr of ["aria-invalid", "aria-describedby"]) {
      const value = element.getAttribute(attr)
      if (value) editor.editDiv.setAttribute(attr, value)
      else editor.editDiv.removeAttribute(attr)
    }
  }

  editorTargetDisconnected(element) {
    this.teardownEditor(element)
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.beforeCache)
    document.removeEventListener("turbo:morph", this.onMorph)
    this.teardownEditors()
    this.fetchPreview.cancel?.()
    this.invalidatePreview()
  }

  updatePreview() {
    this.invalidatePreview()
    this.fetchPreview(this.previewRevision)
  }

  invalidatePreview() {
    this.previewRevision += 1
    this.previewAbortController?.abort()
    this.previewAbortController = null
  }

  async fetchPreview(revision) {
    const path = this.previewPathValue

    if (!this.hasFormTarget || !path) return

    const abortController = new AbortController()
    this.previewAbortController = abortController

    const formData = new FormData(this.formTarget)
    formData.delete("_method") // remove PATCH Rails form _method
    const params = new URLSearchParams(formData)

    try {
      const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
      const headers = { Accept: "application/json" }
      if (csrfToken) headers["X-CSRF-Token"] = csrfToken

      const response = await fetch(path, {
        method: "POST",
        body: params,
        signal: abortController.signal,
        credentials: "same-origin",
        headers
      })

      if (abortController.signal.aborted || revision !== this.previewRevision) return
      if (!response.ok) return

      const data = await response.json()
      Object.keys(data.previews || {}).forEach((locale) => {
        const iframe = document.getElementById(`mail_preview_${locale}`)
        if (iframe) iframe.srcdoc = data.previews[locale]
      })
    } catch (error) {
      if (error.name !== "AbortError") console.error(error)
    } finally {
      if (this.previewAbortController === abortController) {
        this.previewAbortController = null
      }
    }
  }

  teardownEditors() {
    for (const element of this.editors.keys()) {
      this.teardownEditor(element)
    }
    this.editorTargets.forEach((element) => this.removeCachedWrappers(element))
  }

  teardownEditor(element) {
    const editor = this.editors.get(element)
    if (!editor) return

    editor.jar.destroy()
    editor.wrap.remove()
    if (editor.wasRequired) element.required = true
    this.editors.delete(element)
  }

  removeCachedWrappers(element) {
    let prev = element.previousElementSibling
    while (prev && this.isEditorWrapper(prev)) {
      const stale = prev
      prev = prev.previousElementSibling
      stale.remove()
    }
  }

  isEditorWrapper(element) {
    return (
      element.classList.contains("codejar-wrap") || element.classList.contains("codejar-editor")
    )
  }
}
