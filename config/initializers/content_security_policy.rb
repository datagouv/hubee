# Be sure to restart your server when you modify this file.

# Politique CSP minimale (defense-in-depth).
# Dérivée du stack V2 (importmap + DSFR), pas recopiée du code V1 :
# - script-src et style-src : 'self' + nonce, sans 'unsafe-inline'. importmap-rails pose
#   le nonce sur ses balises ; la barre de progression de Turbo le lit dans csp_meta_tag.
#   Le DSFR modifie les styles par l'API style des éléments, que la CSP ne bloque pas.
Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self
    # Sans repli sur default-src : à poser explicitement.
    policy.base_uri :self
    # Vaut pour toute la chaîne de redirections née d'un formulaire. Les départs vers ProConnect,
    # qui rebondit vers le fournisseur d'identité de l'agent, passent par une page relais : leur
    # navigation ne naît d'aucun formulaire, et 'self' suffit.
    policy.form_action :self
    policy.frame_ancestors :none
    policy.object_src :none
    policy.img_src :self, :data
    policy.font_src :self, :data
    policy.connect_src :self
    policy.script_src :self
    policy.style_src :self
  end

  # Nonce aléatoire par requête (et non request.session.id) : V2 n'utilise pas
  # de session, donc session.id serait nil → nonce vide → CSP inopérante.
  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src style-src]
end
