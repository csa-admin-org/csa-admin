export function syncCodeEditorTextarea(textarea, value) {
  if (textarea.value === value) return

  textarea.value = value
  textarea.dispatchEvent(new Event("code-editor:sync"))
}

export async function fetchPreviewHtml(url, body, { signal } = {}) {
  const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
  const headers = { Accept: "text/html" }
  if (csrfToken) headers["X-CSRF-Token"] = csrfToken

  const response = await fetch(url, {
    method: "POST",
    body,
    signal,
    credentials: "same-origin",
    headers
  })

  if (response.redirected || !response.ok) return null

  return response.text()
}
