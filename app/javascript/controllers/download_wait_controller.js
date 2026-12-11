import { Controller } from "@hotwired/stimulus"

// Accompagne un téléchargement qui tarde sur le détail d'un télédossier. Le navigateur ne dit pas
// à la page qu'un téléchargement a démarré : au clic, la page ajoute un jeton au lien, et la
// réponse qui remet le fichier pose un cookie de ce nom (Portail::DownloadStartSignal). La page le
// guette. S'il tarde, une fenêtre d'attente s'ouvre ; s'il ne vient jamais, le délai de secours
// rend la main. Un refus remplace la page : rien à prévoir. Tous les textes viennent du serveur,
// dans les `<template>` de la fenêtre ; les délais, de l'enveloppe et du lien cliqué. Une fois le
// fichier parti, la page se relit en morphing, cette relecture seulement : l'historique et les
// actions suivent, sans rien perdre de ce que l'agent avait commencé. Posé sur la page, le morphing
// vaudrait aussi pour le retour d'un changement d'état, et garderait la saisie qui vient de partir.
const COOKIE_PREFIX = "telechargement-"
const STEPS = 3
const SECOND = 1000
// Le temps du fondu du message tournant (application.css).
const FADE = 300

export default class extends Controller {
  static targets = ["link", "dialog", "loader", "title", "name", "stepper", "stepTitle", "stepState", "next",
    "nextTitle", "message", "elapsed", "range", "progress", "fallback", "footer"]

  static values = { openDelay: Number, startedDuration: Number, pollInterval: Number, tipInterval: Number }

  connect() {
    this.timers = new Set()
    this.locked = []
    // Une page remise en cache ne doit jamais revenir en « Préparation… », fenêtre ouverte.
    this.reset = this.reset.bind(this)
    this.keepInput = this.keepInput.bind(this)
    this.keepDisclosure = this.keepDisclosure.bind(this)
    this.endRefresh = () => { this.refreshing = false }
    document.addEventListener("turbo:before-cache", this.reset)
    document.addEventListener("turbo:before-morph-element", this.keepInput)
    document.addEventListener("turbo:before-morph-attribute", this.keepDisclosure)
    document.addEventListener("turbo:load", this.endRefresh)
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.reset)
    document.removeEventListener("turbo:before-morph-element", this.keepInput)
    document.removeEventListener("turbo:before-morph-attribute", this.keepDisclosure)
    document.removeEventListener("turbo:load", this.endRefresh)
    this.reset()
  }

  start(event) {
    // Nouvel onglet, nouvelle fenêtre, enregistrement : la page reste là, rien à accompagner.
    if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey || event.button !== 0) return
    // Un seul téléchargement à la fois : un second clic ferait abandonner le premier, dont l'amont
    // a déjà écrit la trace.
    if (this.pending) {
      event.preventDefault()
      return
    }

    const link = event.currentTarget
    const token = randomToken()
    const href = link.getAttribute("href")
    // Réécrit avant que le navigateur ne suive le lien : il lit le `href` après ce gestionnaire.
    const url = new URL(link.href)
    url.searchParams.set("jeton", token)
    link.href = url.toString()

    this.pending = { link, token, params: event.params, startedAt: Date.now(), opened: false }
    // Au tour suivant seulement : la navigation est partie, retirer les `href` ne l'annule pas.
    this.later(() => this.lock(link, href), 0)
    this.every(() => this.poll(), this.pollIntervalValue)
    // Un fichier qui part vite ne montre rien : la fenêtre ne s'ouvre que si l'attente dure.
    this.later(() => this.open(), this.openDelayValue)
    this.later(() => this.giveUp(), event.params.fallback)
  }

  close() {
    this.conceal()
    this.restoreFocus()
  }

  // privé

  poll() {
    const name = `${COOKIE_PREFIX}${this.pending.token}`
    if (!document.cookie.split("; ").some((cookie) => cookie.startsWith(`${name}=`))) return

    document.cookie = `${name}=; max-age=0; path=/`
    const { opened } = this.pending
    this.pending = null
    this.clearTimers()
    if (!opened) return this.done()

    // Le fichier part : la dernière étape reste lisible une seconde avant que la fenêtre ne se ferme.
    this.showStep(3)
    this.loaderTarget.classList.add("is-done")
    this.say(this.text("started"))
    this.later(() => {
      this.conceal()
      this.done()
    }, this.startedDurationValue)
  }

  done() {
    this.unlock()
    this.restoreFocus()
    this.dispatch("started")
    // L'amont a écrit la trace avant d'envoyer le premier octet : la relecture la montre.
    this.refreshing = true
    window.Turbo.visit(window.location.href, {
      action: "replace", shouldCacheSnapshot: false, refresh: { method: "morph", scroll: "preserve" }
    })
  }

  // Le morphing remet chaque champ à son rendu serveur : un état choisi, un message en cours
  // seraient perdus. La saisie passe dans le nouveau rendu, qui garde la main sur le reste : états
  // proposés, champ grisé à l'historique presque plein.
  keepInput(event) {
    if (this.refreshing) carryInput(event.detail.currentElement, event.detail.newElement)
  }

  // Le DSFR ouvre accordéons et repliables en script : le rendu serveur les refermerait, saisie
  // comprise. Leur ouverture reste celle que l'agent a laissée.
  keepDisclosure(event) {
    if (!this.refreshing) return

    const { attributeName } = event.detail
    const element = event.target
    if (attributeName === "aria-expanded") return event.preventDefault()
    if (element.classList.contains("fr-collapse") && ["class", "style"].includes(attributeName)) event.preventDefault()
  }

  open() {
    const { kind, name, range } = this.pending.params
    this.pending.opened = true
    this.kind = kind
    this.titleTarget.textContent = this.text(`${kind}-title`)
    this.nameTarget.textContent = name
    this.rangeTarget.textContent = range ? interpolate(this.text("range"), { range }) : ""
    this.progressTarget.hidden = false
    this.fallbackTarget.hidden = true
    this.footerTarget.hidden = true
    this.loaderTarget.hidden = false
    this.loaderTarget.classList.remove("is-done")
    // La demande est partie depuis le délai d'ouverture : l'attente en est à la récupération.
    this.showStep(2)
    this.tip = 0
    this.messageTarget.textContent = this.texts(`${kind}-tip`)[0]
    this.tick()
    this.every(() => this.tick(), SECOND)
    this.every(() => this.nextTip(), this.tipIntervalValue)
    window.dsfr(this.dialogTarget).modal.disclose()
    // Rien n'est focalisable dans la fenêtre pendant l'attente : son titre prend le focus, et le
    // lecteur d'écran annonce ce qui se passe. Le DSFR n'affiche la fenêtre qu'aux images suivantes.
    this.focusTitle(30)
  }

  focusTitle(attempts) {
    const title = this.dialogTarget.querySelector("#download-wait-title")
    if (!this.dialogTarget.hasAttribute("open") || attempts === 0) return
    title.focus()
    if (document.activeElement !== title) requestAnimationFrame(() => this.focusTitle(attempts - 1))
  }

  tick() {
    const elapsed = Date.now() - this.pending.startedAt
    this.elapsedTarget.textContent = interpolate(this.text("elapsed"), { elapsed: this.duration(elapsed) })
    const { overdue } = this.pending.params
    if (overdue && elapsed > overdue) this.say(this.text("overdue"))
  }

  nextTip() {
    const { overdue } = this.pending.params
    if (overdue && Date.now() - this.pending.startedAt > overdue) return

    const tips = this.texts(`${this.kind}-tip`)
    this.tip = (this.tip + 1) % tips.length
    this.say(tips[this.tip])
  }

  // Aucun signal : peut-être un navigateur qui bloque le cookie, peut-être un réseau coupé. La
  // fenêtre ne retient jamais l'agent : elle dit quoi vérifier et rend la main.
  giveUp() {
    this.pending = null
    this.clearTimers()
    this.unlock()
    this.titleTarget.textContent = this.text("fallback-title")
    this.progressTarget.hidden = true
    this.loaderTarget.hidden = true
    this.fallbackTarget.hidden = false
    this.footerTarget.hidden = false
    this.footerTarget.querySelector("button").focus()
  }

  showStep(step) {
    const steps = this.texts(`${this.kind}-step`)
    this.stepperTarget.dataset.frCurrentStep = step
    this.stepTitleTarget.textContent = steps[step - 1]
    this.stepStateTarget.textContent = interpolate(this.text("step-state"), { current: step, total: STEPS })
    this.nextTarget.hidden = step === STEPS
    if (step < STEPS) this.nextTitleTarget.textContent = steps[step]
  }

  say(text) {
    if (this.messageTarget.textContent === text) return

    this.messageTarget.classList.add("is-fading")
    this.later(() => {
      this.messageTarget.textContent = text
      this.messageTarget.classList.remove("is-fading")
    }, FADE)
  }

  // Tous les liens de téléchargement à la façon d'un lien désactivé du DSFR, et les envois du
  // formulaire d'état : rien qui ajoute un événement pendant que l'amont en écrit un.
  lock(clicked, clickedHref) {
    for (const link of this.linkTargets) {
      if (!link.hasAttribute("href")) continue

      const href = link === clicked ? clickedHref : link.getAttribute("href")
      const focused = link === document.activeElement
      this.locked.push({ element: link, href, html: link.innerHTML })
      link.removeAttribute("href")
      link.setAttribute("role", "link")
      link.setAttribute("aria-disabled", "true")
      if (link === clicked) link.textContent = this.text("preparing")
      // Sans `href`, le lien n'est plus focalisable : le focus ne tombe pas sur la page.
      if (focused) {
        link.setAttribute("tabindex", "-1")
        link.focus()
      }
    }
    this.returnFocus = clicked
    for (const button of this.element.querySelectorAll("#instruction [type='submit']")) {
      if (button.disabled) continue

      this.locked.push({ element: button })
      button.disabled = true
    }
  }

  unlock() {
    for (const { element, href, html } of this.locked) {
      if (href === undefined) {
        element.disabled = false
        continue
      }
      element.setAttribute("href", href)
      element.removeAttribute("role")
      element.removeAttribute("aria-disabled")
      element.removeAttribute("tabindex")
      element.innerHTML = html
    }
    this.locked = []
  }

  // Le DSFR n'a pas de bouton d'ouverture à qui rendre le focus : il revient au lien cliqué, s'il
  // l'avait quitté pour la fenêtre ou s'il l'a perdu.
  restoreFocus() {
    const link = this.returnFocus
    this.returnFocus = null
    const lost = document.activeElement === document.body || this.dialogTarget.contains(document.activeElement)
    if (link?.isConnected && link.hasAttribute("href") && (lost || document.activeElement === link)) link.focus()
  }

  reset() {
    this.pending = null
    this.refreshing = false
    this.returnFocus = null
    this.clearTimers()
    this.unlock()
    this.conceal()
  }

  conceal() {
    if (this.dialogTarget.open) window.dsfr(this.dialogTarget).modal.conceal()
  }

  later(callback, delay) {
    const id = setTimeout(() => {
      this.timers.delete(id)
      callback()
    }, delay)
    this.timers.add(id)
  }

  every(callback, delay) {
    const id = setInterval(callback, delay)
    this.timers.add(id)
  }

  clearTimers() {
    for (const id of this.timers) {
      clearTimeout(id)
      clearInterval(id)
    }
    this.timers.clear()
  }

  duration(milliseconds) {
    const seconds = Math.floor(milliseconds / SECOND)
    if (seconds < 60) return interpolate(this.text("seconds"), { seconds })

    return interpolate(this.text("minutes"), {
      minutes: Math.floor(seconds / 60),
      seconds: String(seconds % 60).padStart(2, "0")
    })
  }

  text(key) {
    return this.texts(key)[0]
  }

  texts(key) {
    return [...this.element.querySelectorAll(`template[data-text="${key}"]`)].map((template) =>
      template.content.textContent.trim()
    )
  }
}

// 32 caractères hexadécimaux : le format que le serveur accepte (Portail::DownloadStartSignal::TOKEN).
function randomToken() {
  const bytes = crypto.getRandomValues(new Uint8Array(16))
  return [...bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("")
}

function carryInput(current, next) {
  if (!edited(current) || current.tagName !== next?.tagName) return

  if (current instanceof HTMLSelectElement) {
    const chosen = new Set([...current.selectedOptions].map((option) => option.value))
    for (const option of next.options) option.toggleAttribute("selected", chosen.has(option.value))
  } else if (current instanceof HTMLTextAreaElement) {
    next.value = current.value
  } else {
    next.setAttribute("value", current.value)
  }
}

function edited(element) {
  if (element instanceof HTMLSelectElement) {
    return [...element.options].some((option) => option.selected !== option.defaultSelected)
  }
  if (element instanceof HTMLTextAreaElement) return element.value !== element.defaultValue
  if (element instanceof HTMLInputElement && element.type !== "file") return element.value !== element.defaultValue
  return false
}

function interpolate(text, values) {
  return text.replace(/%\{(\w+)\}/g, (match, key) => (key in values ? values[key] : match))
}
