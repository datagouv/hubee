import { Controller } from "@hotwired/stimulus"

// Les champs qui dépendent d'un choix fait par boutons radio. Chaque bloc cible dit le groupe qu'il suit
// (`data-conditional-field-name`), les valeurs qui le montrent (`-when`) ou qui le masquent (`-unless`),
// séparées par des espaces, et ce qu'il devient sinon (`-effect`) : caché (`hide`, par défaut) ou grisé
// (`disable`, ses champs ne partent pas). Un bloc caché reste envoyé ; un bloc qui porte une erreur reste
// visible, son message doit se lire. Usages : portail/subscriptions/_settings_form (jour d'activation,
// éditeur délégué, adresses destinataires).
export default class extends Controller {
  static targets = ["block"]

  connect() {
    this.update()
  }

  update() {
    this.blockTargets.forEach((block) => this.apply(block, this.matches(block)))
  }

  matches(block) {
    const { conditionalFieldName: name, conditionalFieldWhen: when, conditionalFieldUnless: unless } = block.dataset
    const value = this.element.querySelector(`input[name="${name}"]:checked`)?.value
    if (when !== undefined) return when.split(" ").includes(value)
    return !unless.split(" ").includes(value)
  }

  apply(block, shown) {
    if (block.dataset.conditionalFieldEffect === "disable") {
      block.querySelectorAll("input, select, textarea").forEach((field) => { field.disabled = !shown })
      block.classList.toggle("fr-input-group--disabled", !shown)
    } else {
      block.hidden = !shown && !block.querySelector(".fr-message--error")
    }
  }
}
