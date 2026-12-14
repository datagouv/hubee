# frozen_string_literal: true

module PortailSupportMailHelper
  SUPPORT_MAILTO = "mailto:support@hubee.numerique.gouv.fr?"

  # Le sujet et le corps décodés d'un lien vers un courriel au support prérempli.
  def support_mail(link)
    expect(link[:href]).to start_with(SUPPORT_MAILTO)
    URI.decode_www_form(link[:href].delete_prefix(SUPPORT_MAILTO)).to_h.transform_keys(&:to_sym)
  end
end

RSpec.configure do |config|
  config.include PortailSupportMailHelper, type: :request
end
