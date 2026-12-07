import { Controller } from "@hotwired/stimulus"

// Les deux bornes d'une période se limitent l'une l'autre pendant la saisie : le calendrier grise les
// dates impossibles et le navigateur refuse l'envoi d'une période inversée. Le serveur reste l'autorité.
export default class extends Controller {
  static targets = ["from", "to"]
  static values = { today: String }

  connect() {
    this.bound()
  }

  bound() {
    this.toTarget.min = this.fromTarget.value
    this.fromTarget.max = this.toTarget.value || this.todayValue
  }
}
