import { Controller } from "@hotwired/stimulus"
import { debounce } from "throttle-debounce"
import { fetchPreviewHtml, syncCodeEditorTextarea } from "admin/liquid_preview"

const CASE_EXTRA_PATTERN = /\{%\s*case\s+extra\s*%\}/
const PREVIEW_FIELD_PATTERN =
  /^organization\[basket_price_extra_(?:title|public_title|label|label_detail|dynamic_pricing)/

export default class extends Controller {
  static get targets() {
    return ["rows", "row", "rowTemplate", "extrasInput", "yearlyCheckbox", "preview", "advanced"]
  }

  static get values() {
    return {
      previewUrl: String,
      locales: Array,
      labelStructured: Object,
      detailStructured: Object,
      defaultTemplates: Object,
      defaultDetailLiquid: String,
      detailYearlyPrefix: String,
      yearlyPlaceholder: String
    }
  }

  initialize() {
    this.fetchPreview = debounce(250, this._fetchPreview.bind(this))
    this.previewRevision = 0
    this.labelsDirty = new Set()
    this.detailsDirty = new Set()
    this.manualLabels = new Set()
    this.manualDetails = new Set()
  }

  connect() {
    this.form?.addEventListener("input", this._onFormInput)
    if (this.hasAdvancedTarget && window.location.hash === "#basket_price_extra_dynamic_pricing") {
      this.advancedTarget.open = true
      requestAnimationFrame(() => {
        document
          .getElementById("basket_price_extra_dynamic_pricing")
          ?.scrollIntoView({ block: "center" })
      })
    }
  }

  disconnect() {
    this.form?.removeEventListener("input", this._onFormInput)
    this.fetchPreview.cancel?.()
    this.previewAbortController?.abort()
  }

  get form() {
    return this.element.closest("form")
  }

  get liquidFieldConfigs() {
    return [
      {
        role: "label",
        kind: "label",
        structured: this.labelStructuredValue,
        dirty: this.labelsDirty,
        manual: this.manualLabels,
        compile: (locale) => this.compileLabels(locale)
      },
      {
        role: "detail",
        kind: "label_detail",
        structured: this.detailStructuredValue,
        dirty: this.detailsDirty,
        manual: this.manualDetails,
        compile: (locale) => this.compileDetails(locale)
      }
    ]
  }

  addRow() {
    const fragment = this.rowTemplateTarget.content.cloneNode(true)
    this.rowsTarget.appendChild(fragment)
    const row = this.rowTargets[this.rowTargets.length - 1]
    const amountInput = row?.querySelector('[data-role="amount"]')
    this.updateRowPlaceholders(row)
    amountInput?.focus()
  }

  removeRow(event) {
    const row = event.currentTarget.closest("tr")
    if (!row) return

    this.markRowOverridesDirty(row)
    row.remove()
    this.syncExtras()
    this.syncDirtyOrCaseLiquid()
    this.schedulePreview()
  }

  onAmountChange(event) {
    const row = event.currentTarget.closest("tr")
    if (row) this.updateRowPlaceholders(row)
    this.syncExtras()
    this.syncDirtyOrCaseLiquid()
    this.schedulePreview()
  }

  onLabelChange(event) {
    const locale = event.currentTarget.dataset.locale
    if (!locale) return

    this.manualLabels.delete(locale)
    this.labelsDirty.add(locale)
    this.compileLabels(locale)
    this.schedulePreview()
  }

  onDetailChange(event) {
    const locale = event.currentTarget.dataset.locale
    if (!locale) return

    this.manualDetails.delete(locale)
    this.detailsDirty.add(locale)
    this.compileDetails(locale)
    this.schedulePreview()
  }

  onYearlyToggle() {
    this.localesValue.forEach((locale) => {
      if (!this.detailStructuredValue[locale] || this.manualDetails.has(locale)) return

      this.detailsDirty.add(locale)
      this.compileDetails(locale)
    })
    this.rowTargets.forEach((row) => this.updateRowPlaceholders(row))
    this.schedulePreview()
  }

  _onFormInput = (event) => {
    const name = event.target?.name || ""
    if (!PREVIEW_FIELD_PATTERN.test(name)) return

    const labelMatch = name.match(/^organization\[basket_price_extra_label_([a-z]+)\]$/)
    if (labelMatch) this.manualLabels.add(labelMatch[1])

    const detailMatch = name.match(/^organization\[basket_price_extra_label_detail_([a-z]+)\]$/)
    if (detailMatch) this.manualDetails.add(detailMatch[1])

    this.schedulePreview()
  }

  markRowOverridesDirty(row) {
    this.liquidFieldConfigs.forEach(({ role, dirty, manual }) => {
      row.querySelectorAll(`[data-role="${role}"]`).forEach((input) => {
        const locale = input.dataset.locale
        if (locale && input.value.trim() && !manual.has(locale)) {
          dirty.add(locale)
        }
      })
    })
  }

  hasAnyOverrideInput(role, locale) {
    return this.rowTargets.some((row) => {
      const input = row.querySelector(`[data-role="${role}"][data-locale="${locale}"]`)
      return Boolean(input?.value.trim())
    })
  }

  syncExtras() {
    const amounts = this.parsedRows().map((r) => this.formatNumber(r.amount))
    this.extrasInputTarget.value = amounts.join(", ")
  }

  syncDirtyOrCaseLiquid() {
    this.localesValue.forEach((locale) => {
      this.liquidFieldConfigs.forEach(({ role, kind, structured, dirty, manual, compile }) => {
        if (!structured[locale] || manual.has(locale)) return

        const textarea = this.liquidTextarea(kind, locale)
        const isCaseTemplate = CASE_EXTRA_PATTERN.test(textarea?.value || "")
        if (dirty.has(locale) || isCaseTemplate || this.hasAnyOverrideInput(role, locale)) {
          dirty.add(locale)
          compile(locale)
        }
      })
    })
  }

  compileLabels(locale) {
    const textarea = this.liquidTextarea("label", locale)
    if (!textarea) return

    const overrides = this.parsedRows()
      .map((r) => [r.amount, r.labels[locale] || ""])
      .filter(([, text]) => text.length > 0)

    let compiled = ""
    if (overrides.length > 0) {
      const branches = overrides.map(
        ([amount, text]) => `{% when ${this.formatNumber(amount)} %}${text}`
      )
      compiled = `{% case extra %}\n${branches.join("\n")}\n{% endcase %}`
    }

    syncCodeEditorTextarea(textarea, compiled)
  }

  compileDetails(locale) {
    const textarea = this.liquidTextarea("label_detail", locale)
    if (!textarea) return

    const showYearly = this.hasYearlyCheckboxTarget && this.yearlyCheckboxTarget.checked
    const overrides = this.parsedRows()
      .map((r) => [r.amount, r.details[locale] || ""])
      .filter(([, text]) => text.length > 0)

    let compiled = ""
    if (overrides.length === 0) {
      compiled = showYearly ? this.defaultDetailLiquidValue : ""
    } else {
      const branches = overrides.map(([amount, text]) => {
        const body = showYearly && amount !== 0 ? `${this.detailYearlyPrefixValue}${text}` : text
        return `{% when ${this.formatNumber(amount)} %}${body}`
      })
      if (showYearly) {
        branches.push(`{% else %}${this.defaultDetailLiquidValue}`)
      }
      compiled = `{% case extra %}\n${branches.join("\n")}\n{% endcase %}`
    }

    syncCodeEditorTextarea(textarea, compiled)
  }

  updateRowPlaceholders(row) {
    const amountRaw = row.querySelector('[data-role="amount"]')?.value?.trim()
    const amount = amountRaw === "" || amountRaw == null ? NaN : Number(amountRaw)
    const showYearly = this.hasYearlyCheckboxTarget && this.yearlyCheckboxTarget.checked

    row.querySelectorAll('[data-role="label"]').forEach((input) => {
      const locale = input.dataset.locale
      if (!locale) return

      input.placeholder = Number.isFinite(amount)
        ? this.defaultLabelPlaceholder(amount, locale)
        : ""
    })

    row.querySelectorAll('[data-role="detail"]').forEach((input) => {
      const locale = input.dataset.locale
      if (!locale) return

      input.placeholder =
        showYearly && Number.isFinite(amount) && amount > 0 ? this.yearlyPlaceholderValue : ""
    })
  }

  defaultLabelPlaceholder(amount, locale) {
    const tpl = this.defaultTemplatesValue[locale]
    if (!tpl) return ""
    if (amount === 0) return tpl.base

    const sign = amount > 0 ? "+" : "-"
    const formatted = Math.abs(amount).toFixed(2)
    return tpl.non_zero.replace("__SIGN__", sign).replace("__AMOUNT__", formatted)
  }

  parsedRows() {
    const seen = new Set()
    const list = []
    this.rowTargets.forEach((row) => {
      const raw = row.querySelector('[data-role="amount"]')?.value?.trim()
      if (raw === "" || raw == null) return
      const amount = Number(raw)
      if (!Number.isFinite(amount) || seen.has(amount)) return
      seen.add(amount)

      const labels = {}
      row.querySelectorAll('[data-role="label"]').forEach((input) => {
        labels[input.dataset.locale] = input.value.trim()
      })
      const details = {}
      row.querySelectorAll('[data-role="detail"]').forEach((input) => {
        details[input.dataset.locale] = input.value.trim()
      })

      list.push({ amount, labels, details })
    })
    return list
  }

  formatNumber(num) {
    return num === 0 ? "0" : String(num)
  }

  liquidTextarea(kind, locale) {
    return this.form?.querySelector(
      `textarea[name="organization[basket_price_extra_${kind}_${locale}]"]`
    )
  }

  schedulePreview() {
    this.previewRevision += 1
    this.previewAbortController?.abort()
    this.fetchPreview(this.previewRevision)
  }

  async _fetchPreview(revision) {
    if (!this.hasPreviewTarget || !this.hasPreviewUrlValue || !this.form) return

    const abortController = new AbortController()
    this.previewAbortController = abortController

    const formData = new FormData(this.form)
    formData.delete("_method")
    const params = new URLSearchParams(formData)

    try {
      const html = await fetchPreviewHtml(this.previewUrlValue, params, {
        signal: abortController.signal
      })

      if (abortController.signal.aborted || revision !== this.previewRevision || html === null) {
        return
      }

      this.previewTarget.innerHTML = html
    } catch (error) {
      if (error.name !== "AbortError") console.error(error)
    } finally {
      if (this.previewAbortController === abortController) {
        this.previewAbortController = null
      }
    }
  }
}
