import { Controller } from "@hotwired/stimulus"

// L'éditeur délégué n'existe qu'en mode API : le champ suit le mode d'accès coché. Caché, il reste envoyé ;
// le serveur ignore l'éditeur hors mode API.
export default class extends Controller {
  static targets = ["field"]
  static values = { api: String }

  toggle() {
    const accessMode = this.element.querySelector("input[name='subscription[access_mode]']:checked")?.value
    this.fieldTarget.hidden = accessMode !== this.apiValue
  }
}
