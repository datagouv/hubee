import { Controller } from "@hotwired/stimulus"

// L'étendue des flux d'un administrateur local : tous, ou certains. Tous : les cases des flux sont cachées et
// désactivées, le navigateur n'en envoie aucune, et un administrateur local sans habilitation voit tous les
// flux. Certains : elles reviennent, en retrait, cochées comme avant. Choisir l'administrateur local propose
// tous les flux ; le membre, qui a toujours une habilitation, n'a que les cases. Le serveur reste l'autorité :
// il refuse « certains » sans case cochée.
export default class extends Controller {
  static targets = ["role", "scope", "all", "some", "code", "statuses"]

  pickRole() {
    const localAdministrator = this.roleTargets.find((role) => role.checked)?.value === "local_administrator"
    this.scopeTarget.hidden = !localAdministrator
    if (localAdministrator) this.allTarget.checked = true
    this.codeTargets.forEach((code) => code.closest(".fr-fieldset__element").classList.toggle("fr-ml-4w", localAdministrator))
    this.pickScope()
  }

  pickScope() {
    const all = !this.scopeTarget.hidden && this.allTarget.checked
    this.codeTargets.forEach((code) => {
      code.disabled = all
      code.closest(".fr-fieldset__element").hidden = all
    })
    if (this.hasStatusesTarget) this.statusesTarget.hidden = all
  }
}
