import { Controller } from "@hotwired/stimulus"
import { debounce } from "throttle-debounce"
import { fetchPreviewHtml, syncCodeEditorTextarea } from "admin/liquid_preview"

export default class extends Controller {
  static get targets() {
    return ["textarea", "customContainer", "simulation"]
  }

  static get values() {
    return {
      previewUrl: String,
      paramName: String,
      presets: Object,
      defaultLogic: String
    }
  }

  initialize() {
    this.fetchSimulation = debounce(250, this._fetchSimulation.bind(this))
    this.revision = 0
  }

  connect() {
    if (this.hasTextareaTarget) {
      this.textareaTarget.addEventListener("input", this._onTextareaInput)
    }
  }

  disconnect() {
    if (this.hasTextareaTarget) {
      this.textareaTarget.removeEventListener("input", this._onTextareaInput)
    }
    this.fetchSimulation.cancel?.()
    this.abortController?.abort()
  }

  selectPreset(event) {
    const preset = event.currentTarget.value
    const isCustom = preset === "custom"

    if (this.hasCustomContainerTarget) {
      this.customContainerTarget.hidden = !isCustom
    }

    if (!isCustom && this.hasTextareaTarget && this.presetsValue[preset] != null) {
      syncCodeEditorTextarea(this.textareaTarget, this.presetsValue[preset])
      this.scheduleSimulation()
    }
  }

  resetDefault() {
    if (!this.hasTextareaTarget || !this.hasDefaultLogicValue) return

    syncCodeEditorTextarea(this.textareaTarget, this.defaultLogicValue)
    this.scheduleSimulation()
  }

  _onTextareaInput = () => {
    this.scheduleSimulation()
  }

  scheduleSimulation() {
    this.revision += 1
    this.abortController?.abort()
    this.fetchSimulation(this.revision)
  }

  async _fetchSimulation(revision) {
    if (!this.hasSimulationTarget || !this.hasPreviewUrlValue || !this.hasTextareaTarget) return

    const abortController = new AbortController()
    this.abortController = abortController

    const params = new URLSearchParams()
    params.append(this.paramNameValue, this.textareaTarget.value)

    try {
      const html = await fetchPreviewHtml(this.previewUrlValue, params, {
        signal: abortController.signal
      })

      if (abortController.signal.aborted || revision !== this.revision || html === null) return

      this.simulationTarget.innerHTML = html
    } catch (error) {
      if (error.name !== "AbortError") console.error(error)
    } finally {
      if (this.abortController === abortController) {
        this.abortController = null
      }
    }
  }
}
