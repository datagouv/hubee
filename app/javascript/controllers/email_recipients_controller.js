import { Controller } from "@hotwired/stimulus"

// URI::MailTo::EMAIL_REGEXP, que le serveur applique : le navigateur ne refuse rien que le serveur accepterait.
const EMAIL = /^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$/
const SEPARATORS = /[\s,;]+/

// Les adresses destinataires en tags. Une adresse invalide ou en double reste dans le champ, signalée : rien
// n'est jeté en silence. Le bloc se cache avec « Aucun courriel », sauf en erreur.
export default class extends Controller {
  static targets = ["frequency", "block", "group", "tags", "tag", "template", "input", "listbox", "option", "messages", "status"]
  static values = {
    off: String, removeLabel: String, addedOne: String, addedMany: String, invalidMessage: String, takenMessage: String
  }

  connect() {
    this.toggle()
  }

  toggle() {
    const off = this.frequencyTargets.find((radio) => radio.checked)?.value === this.offValue
    this.blockTarget.hidden = off && !this.messagesTarget.querySelector(".fr-message--error")
  }

  keydown(event) {
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault()
      this.move(event.key === "ArrowDown" ? 1 : -1)
    } else if (event.key === "Escape") {
      this.close()
    } else if (event.key === "Enter" && this.activeOption) {
      event.preventDefault()
      this.add(this.activeOption.dataset.address)
    } else if (event.key === "Enter" && this.inputTarget.value.trim()) {
      // Un champ vide laisse Entrée envoyer le formulaire.
      event.preventDefault()
      this.commit()
    }
  }

  // « , » et « ; » se lisent dans le texte inséré : le nom de la touche suit la disposition du clavier,
  // et un clavier virtuel ne le donne pas. Une composition en cours se juge à Entrée ou à la sortie du champ.
  input(event) {
    if (event.inputType === "insertText" && !event.isComposing && /[,;]/.test(event.data)) this.commit()
    else this.suggest()
  }

  // Le texte collé n'est dans le champ qu'après l'événement.
  paste() {
    setTimeout(() => this.commit())
  }

  // Quitter la fenêtre ou l'onglet laisse le champ actif dans la page : la saisie reprendra, elle n'est pas jugée.
  leave() {
    if (document.activeElement !== this.inputTarget) this.commit()
  }

  // Le champ se rejuge en entier : ses messages d'avant, du navigateur ou du serveur, sont remplacés.
  commit() {
    this.close()
    const kept = []
    const errors = []
    const added = []
    this.inputTarget.value.split(SEPARATORS).filter(Boolean).forEach((address) => {
      if (!EMAIL.test(address)) {
        kept.push(address)
        errors.push(this.invalidMessageValue.replace("%{address}", address))
      } else if (this.chosen.includes(address.toLowerCase())) {
        kept.push(address)
        errors.push(this.takenMessageValue.replace("%{address}", address))
      } else {
        this.addTag(address)
        added.push(address)
      }
    })
    this.inputTarget.value = kept.join(", ")
    this.dropMessages((message) => message.dataset.place === "field")
    this.messagesTarget.append(...errors.map((error) => this.message(error)))
    this.announce(added)
    this.showState()
  }

  // Le DSFR a déjà retiré le bouton et donné le focus au tag voisin ; sans voisin, le champ le reprend.
  remove(event) {
    if (!event.target.matches(".fr-tag--dismiss")) return

    const address = event.currentTarget.dataset.address.toLowerCase()
    event.currentTarget.remove()
    this.dropMessages((message) => message.dataset.place === "list" || message.dataset.address?.toLowerCase() === address)
    this.showState()
    if (!this.hasTagTarget) this.inputTarget.focus()
  }

  suggest() {
    const typed = this.inputTarget.value.trim().toLowerCase()
    this.open(typed !== "" && this.showMatchingOptions(typed).length > 0)
  }

  // Le champ garde le focus : sa sortie ferait un tag du début tapé.
  keepFocus(event) {
    event.preventDefault()
  }

  pick(event) {
    this.add(event.currentTarget.dataset.address)
  }

  add(address) {
    this.inputTarget.value = address
    this.commit()
    this.inputTarget.focus()
  }

  addTag(address) {
    const tag = this.templateTarget.content.firstElementChild.cloneNode(true)
    tag.dataset.address = address
    const button = tag.querySelector("button")
    button.textContent = address
    button.setAttribute("aria-label", this.removeLabelValue.replace("%{address}", address))
    tag.querySelector("input").value = address
    this.tagsTarget.append(tag)
    this.dropMessages((message) => message.dataset.place === "list")
  }

  message(text) {
    const message = document.createElement("p")
    message.className = "fr-message fr-message--error"
    message.dataset.place = "field"
    message.textContent = text
    return message
  }

  dropMessages(matching) {
    Array.from(this.messagesTarget.children).filter(matching).forEach((message) => message.remove())
  }

  showState() {
    const failing = this.messagesTarget.children.length > 0
    this.groupTarget.classList.toggle("fr-input-group--error", failing)
    this.inputTarget.classList.toggle("fr-input--error", failing)
    this.toggle()
  }

  announce(added) {
    if (added.length === 0) this.statusTarget.textContent = ""
    else if (added.length === 1) this.statusTarget.textContent = this.addedOneValue.replace("%{address}", added[0])
    else this.statusTarget.textContent = this.addedManyValue.replace("%{count}", added.length)
  }

  showMatchingOptions(typed) {
    const chosen = this.chosen
    return this.optionTargets.filter((option) => {
      option.setAttribute("aria-selected", "false")
      option.hidden = !option.dataset.address.startsWith(typed) || chosen.includes(option.dataset.address)
      return !option.hidden
    })
  }

  move(step) {
    if (this.listboxTarget.hidden) this.open(this.showMatchingOptions(this.inputTarget.value.trim().toLowerCase()).length > 0)
    const options = this.optionTargets.filter((option) => !option.hidden)
    if (this.listboxTarget.hidden || options.length === 0) return

    const current = options.indexOf(this.activeOption)
    const next = current === -1 ? options.at(step > 0 ? 0 : -1) : options[(current + step + options.length) % options.length]
    options.forEach((option) => option.setAttribute("aria-selected", String(option === next)))
    this.inputTarget.setAttribute("aria-activedescendant", next.id)
    next.scrollIntoView({ block: "nearest" })
  }

  open(expanded) {
    this.listboxTarget.hidden = !expanded
    this.inputTarget.setAttribute("aria-expanded", String(expanded))
    if (!expanded) this.inputTarget.removeAttribute("aria-activedescendant")
  }

  close() {
    this.open(false)
  }

  get activeOption() {
    if (this.listboxTarget.hidden) return null
    return this.optionTargets.find((option) => !option.hidden && option.getAttribute("aria-selected") === "true") || null
  }

  // Sans casse, comme le serveur les compare.
  get chosen() {
    return this.tagTargets.map((tag) => tag.dataset.address.toLowerCase())
  }
}
