import { Controller } from "@hotwired/stimulus"

// URI::MailTo::EMAIL_REGEXP, que le serveur applique : le navigateur ne refuse rien que le serveur accepterait.
const EMAIL = /^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$/
const SEPARATORS = /[\s,;]+/

// Les adresses destinataires en tags. Une adresse invalide, en double ou au-delà du maximum reste dans le champ, signalée : rien
// n'est jeté en silence. Chaque changement des messages est signalé (`email-recipients:changed`) : le bloc,
// caché avec « Aucun courriel » sauf en erreur, se rejuge (contrôleur conditional-field).
export default class extends Controller {
  static targets = ["group", "addOption", "count", "tags", "tag", "template", "input", "listbox", "option", "messages", "status"]
  static values = {
    removeLabel: String, addLabel: String, countNone: String, countOne: String, countMany: String, addedOne: String, addedMany: String, invalidMessage: String, takenMessage: String, max: Number, tooManyMessage: String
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
      } else if (this.tagTargets.length >= this.maxValue) {
        kept.push(address)
        if (!errors.includes(this.tooManyMessageValue)) errors.push(this.tooManyMessageValue)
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
    this.countTarget.textContent = this.countText(this.tagTargets.length)
  }

  // Le DSFR a déjà retiré le bouton et donné le focus au tag voisin ; sans voisin, le champ le reprend.
  remove(event) {
    if (!event.target.matches(".fr-tag--dismiss")) return

    const address = event.currentTarget.dataset.address.toLowerCase()
    event.currentTarget.remove()
    this.dropMessages((message) => message.dataset.place === "list" || message.dataset.address?.toLowerCase() === address)
    this.showState()
    this.countTarget.textContent = this.countText(this.tagTargets.length)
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
    this.dispatch("changed")
  }

  announce(added) {
    if (added.length === 0) this.statusTarget.textContent = ""
    else if (added.length === 1) this.statusTarget.textContent = this.addedOneValue.replace("%{address}", added[0])
    else this.statusTarget.textContent = this.addedManyValue.replace("%{count}", added.length)
  }

  // Les suggestions qui commencent par le texte tapé, et en tête l'adresse tapée elle-même, valide, quand aucune
  // suggestion ne l'est déjà : de quoi l'ajouter sans connaître la touche Entrée.
  showMatchingOptions(typed) {
    const chosen = this.chosen
    const suggested = this.optionTargets.filter((option) => option !== this.addOptionTarget)
    const address = this.inputTarget.value.trim()
    const addable = EMAIL.test(address) && !chosen.includes(typed) && !suggested.some((option) => option.dataset.address === typed)
    this.addOptionTarget.dataset.address = address
    this.addOptionTarget.textContent = this.addLabelValue.replace("%{address}", address)
    this.addOptionTarget.hidden = !addable
    return this.optionTargets.filter((option) => {
      option.setAttribute("aria-selected", "false")
      if (option !== this.addOptionTarget) {
        option.hidden = !option.dataset.address.startsWith(typed) || chosen.includes(option.dataset.address)
      }
      return !option.hidden
    })
  }

  countText(count) {
    if (count === 0) return this.countNoneValue
    if (count === 1) return this.countOneValue
    return this.countManyValue.replace("%{count}", count)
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
