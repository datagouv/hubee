# frozen_string_literal: true

require "rails_helper"

# La CSP minimale (defense-in-depth) est active dans tous les environnements via
# config/initializers/content_security_policy.rb. On vérifie ici le contrat de la
# politique sur une réponse HTML rendue (page d'accueil du portail).
RSpec.describe "Content Security Policy", type: :request do
  subject(:csp) { response.headers["Content-Security-Policy"] }

  before { get "/" }

  it "sets an enforcing Content-Security-Policy header" do
    expect(response).to have_http_status(:success)
    expect(csp).to be_present
  end

  it "locks the base policy to self and forbids plugins" do
    expect(csp).to include("default-src 'self'")
    expect(csp).to include("object-src 'none'")
    expect(csp).to include("connect-src 'self'")
    expect(csp).to include("img-src 'self' data:")
    expect(csp).to include("font-src 'self' data:")
  end

  it "sets the directives that do not fall back to default-src" do
    expect(csp).to include("base-uri 'self'")
    expect(csp).to include("frame-ancestors 'none'")
  end

  # Ni https: ni le domaine de ProConnect : les départs vers ProConnect passent par la page relais.
  it "lets forms submit to the portal only" do
    expect(csp.split(/;\s*/)).to include("form-action 'self'")
  end

  it "allows scripts only from self with a per-request nonce (importmap)" do
    expect(csp).to match(/script-src 'self' 'nonce-[^']+'/)
  end

  it "allows styles only from self with a per-request nonce (Turbo progress bar)" do
    expect(csp).to match(/style-src 'self' 'nonce-[^']+'/)
    expect(csp).not_to include("unsafe-inline")
  end
end
