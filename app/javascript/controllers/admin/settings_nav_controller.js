import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["nav", "list", "link", "group"]

  connect() {
    if (!this.hasNavTarget || this.groupTargets.length === 0) return

    this.activeGroupId = null
    this.barHeight = 0
    this.scrollOffset = 112
    this.scrollLocked = false
    this.unlockTimer = null
    this.scrollTicking = false

    this.onScroll = this.handleScroll.bind(this)
    this.onResize = this.syncOffsets.bind(this)
    this.onHashChange = this.syncFromHash.bind(this)
    this.onUserScroll = this.unlock.bind(this)
    this.onScrollEnd = this.unlock.bind(this)

    this.adminBar = document.querySelector(".admin-bar")
    this.resizeObserver = new ResizeObserver(this.onResize)
    this.resizeObserver.observe(this.navTarget)
    if (this.adminBar) this.resizeObserver.observe(this.adminBar)

    window.addEventListener("scroll", this.onScroll, { passive: true })
    window.addEventListener("scrollend", this.onScrollEnd, { passive: true })
    window.addEventListener("resize", this.onResize, { passive: true })
    window.addEventListener("hashchange", this.onHashChange)
    window.addEventListener("wheel", this.onUserScroll, { passive: true })
    window.addEventListener("touchstart", this.onUserScroll, { passive: true })
    window.addEventListener("keydown", this.onUserScroll, { passive: true })

    this.syncOffsets()
    if (!this.syncFromHash()) {
      this.syncFromScroll()
    }
    this.syncStuckState()
  }

  disconnect() {
    this.unlock()
    this.resizeObserver?.disconnect()
    window.removeEventListener("scroll", this.onScroll)
    window.removeEventListener("scrollend", this.onScrollEnd)
    window.removeEventListener("resize", this.onResize)
    window.removeEventListener("hashchange", this.onHashChange)
    window.removeEventListener("wheel", this.onUserScroll)
    window.removeEventListener("touchstart", this.onUserScroll)
    window.removeEventListener("keydown", this.onUserScroll)
  }

  select(event) {
    const link = event.currentTarget
    const groupId = link.dataset.groupId
    const group = this.groupTargets.find((el) => el.id === groupId)
    if (!group) return

    event.preventDefault()

    this.syncOffsets()
    this.setActive(groupId)
    this.lockScroll()

    const targetTop = Math.max(
      0,
      group.getBoundingClientRect().top + window.scrollY - this.scrollOffset
    )
    const behavior = this.prefersReducedMotion() ? "auto" : "smooth"
    window.scrollTo({ top: targetTop, behavior })

    if (window.location.hash !== `#${groupId}`) {
      history.replaceState(null, "", `#${groupId}`)
    }
  }

  handleScroll() {
    if (this.scrollTicking) return

    this.scrollTicking = true
    requestAnimationFrame(() => {
      this.syncStuckState()
      if (!this.scrollLocked) {
        this.syncFromScroll()
      }
      this.scrollTicking = false
    })
  }

  lockScroll() {
    this.scrollLocked = true
    clearTimeout(this.unlockTimer)
    this.unlockTimer = setTimeout(() => {
      this.scrollLocked = false
    }, 1500)
  }

  unlock() {
    this.scrollLocked = false
    clearTimeout(this.unlockTimer)
    this.unlockTimer = null
  }

  syncOffsets() {
    this.barHeight = this.adminBar ? Math.round(this.adminBar.getBoundingClientRect().height) : 0
    const navHeight = Math.round(this.navTarget.getBoundingClientRect().height)
    this.scrollOffset = this.barHeight + navHeight + 24

    this.element.style.setProperty("--settings-bar-height", `${this.barHeight}px`)
    this.element.style.setProperty("--settings-scroll-offset", `${this.scrollOffset}px`)
  }

  syncStuckState() {
    const stuck =
      window.scrollY > 0 && this.navTarget.getBoundingClientRect().top <= this.barHeight + 1
    this.navTarget.classList.toggle("is-stuck", stuck)
  }

  syncFromHash() {
    const hash = window.location.hash?.slice(1)
    if (!hash) return false

    let targetId = hash
    try {
      targetId = decodeURIComponent(hash)
    } catch {
      // keep raw hash
    }

    const anchor = document.getElementById(targetId)
    if (!anchor || !this.element.contains(anchor)) return false

    const group = anchor.matches("[data-settings-nav-target='group']")
      ? anchor
      : anchor.closest("[data-settings-nav-target='group']")

    if (!group) return false

    this.setActive(group.id)
    return true
  }

  syncFromScroll() {
    const atBottom =
      window.scrollY > 0 &&
      window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 24

    if (atBottom) {
      const lastGroup = this.groupTargets[this.groupTargets.length - 1]
      this.setActive(lastGroup.id)
      return
    }

    const threshold = this.scrollOffset + 32
    let current = this.groupTargets[0]

    for (const group of this.groupTargets) {
      if (group.getBoundingClientRect().top <= threshold) {
        current = group
      } else {
        break
      }
    }

    if (current) this.setActive(current.id)
  }

  setActive(groupId) {
    if (this.activeGroupId === groupId) return

    this.activeGroupId = groupId
    let activeLink = null

    for (const link of this.linkTargets) {
      const active = link.dataset.groupId === groupId
      link.classList.toggle("is-active", active)
      if (active) {
        link.setAttribute("aria-current", "location")
        activeLink = link
      } else {
        link.removeAttribute("aria-current")
      }
    }

    if (
      activeLink &&
      this.hasListTarget &&
      this.listTarget.scrollWidth > this.listTarget.clientWidth
    ) {
      const listRect = this.listTarget.getBoundingClientRect()
      const linkRect = activeLink.getBoundingClientRect()
      const targetLeft =
        this.listTarget.scrollLeft +
        (linkRect.left - listRect.left) -
        (listRect.width - linkRect.width) / 2

      this.listTarget.scrollTo({
        left: Math.max(0, targetLeft),
        behavior: this.prefersReducedMotion() ? "auto" : "smooth"
      })
    }
  }

  prefersReducedMotion() {
    return window.matchMedia?.("(prefers-reduced-motion: reduce)")?.matches ?? false
  }
}
