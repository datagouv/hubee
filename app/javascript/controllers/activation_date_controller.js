import { Controller } from "@hotwired/stimulus"

// Le jour d'activation ne sert qu'à « Active à partir du » : grisé tant qu'une autre option est cochée.
// Désactivé, il n'est pas envoyé ; sans JavaScript, il reste saisissable et le serveur l'ignore.
export default class extends Controller {
  static targets = ["scheduled", "date", "group"]

  connect() {
    this.toggle()
  }

  toggle() {
    const disabled = !this.scheduledTarget.checked
    this.dateTarget.disabled = disabled
    this.groupTarget.classList.toggle("fr-input-group--disabled", disabled)
  }
}
