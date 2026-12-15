# frozen_string_literal: true

require "rails_helper"

# Un contrôleur anonyme : l'envoi s'éprouve sur ce qu'il remet à Rack, que la spec de requête ne
# voit qu'une fois le corps réassemblé.
RSpec.describe Portail::ChunkedSending, type: :controller do
  controller(ActionController::Base) do
    include Portail::ChunkedSending

    attr_accessor :file_to_send, :relay_to_send

    def index
      send_in_chunks(file_to_send, filename: "relevé.pdf", type: "application/octet-stream")
    end

    def show
      send_relayed(relay_to_send, filename: "relevé.pdf", type: "application/octet-stream")
    end
  end

  before do
    routes.draw do
      get "index" => "anonymous#index"
      get "show" => "anonymous#show"
    end
  end

  def rewound_tempfile(content)
    Tempfile.new.tap do |file|
      file.binmode
      file.write(content)
      file.rewind
    end
  end

  def rack_body
    response.to_a.last
  end

  describe "#send_in_chunks" do
    # Posé par `Rack::TempfileReaper` en production, absent d'un test de contrôleur.
    before { request.env[Rack::RACK_TEMPFILES] = [] }
    after { request.env[Rack::RACK_TEMPFILES].each(&:close!) }

    it "describes the file as an attachment of the given type and size, without charset" do
      controller.file_to_send = rewound_tempfile("%PDF-1.7\n\xFF\xFE".b)

      get :index

      expect(response).to have_http_status(:ok)
      expect(response.headers["Content-Type"]).to eq("application/octet-stream")
      expect(response.headers["Content-Disposition"]).to eq(
        "attachment; filename=\"releve.pdf\"; filename*=UTF-8''relev%C3%A9.pdf"
      )
      expect(response.headers["Content-Length"]).to eq("11")
    end

    it "hands the file over in 64 KB chunks, with no path to reopen" do
      content = Random.bytes(2 * 64.kilobytes) + "fin".b
      controller.file_to_send = rewound_tempfile(content)

      get :index

      chunks = []
      rack_body.each { |chunk| chunks << chunk }
      expect(chunks.map(&:bytesize)).to eq([64.kilobytes, 64.kilobytes, 3])
      expect(chunks.join).to eq(content)
      expect(rack_body).not_to respond_to(:to_path)
    end

    it "registers the file with Rack::TempfileReaper" do
      file = rewound_tempfile("contenu")
      controller.file_to_send = file

      get :index

      expect(request.env[Rack::RACK_TEMPFILES]).to eq([file])
    end
  end

  describe "#send_relayed" do
    before { request.env[Rack::RACK_TEMPFILES] = [] }
    after { request.env[Rack::RACK_TEMPFILES].each(&:close!) }

    def relay_of(size, content = "")
      Portail::HubAPI::AttachmentRelay.new(size:, delivery_id: "d", attachment_id: "a", agent_id: 1).tap do |relay|
        relay.start { relay.write(content) }
      end
    end

    # La taille de la pièce, pas ce que l'amont a déjà servi : un corps plus court que l'annonce est
    # un échec chez l'agent.
    it "describes the piece as an attachment of the announced size, before the upstream has served it" do
      controller.relay_to_send = Portail::HubAPI::AttachmentRelay.new(size: 2048, delivery_id: "d",
        attachment_id: "a", agent_id: 1)

      get :show

      expect(response).to have_http_status(:ok)
      expect(response.headers["Content-Type"]).to eq("application/octet-stream")
      expect(response.headers["Content-Disposition"]).to eq(
        "attachment; filename=\"releve.pdf\"; filename*=UTF-8''relev%C3%A9.pdf"
      )
      expect(response.headers["Content-Length"]).to eq("2048")
    end

    it "hands the relay over as the body, with no path to reopen" do
      controller.relay_to_send = relay_of(7, "octets!")

      get :show

      chunks = []
      rack_body.each { |chunk| chunks << chunk }
      expect(chunks.join).to eq("octets!")
      expect(rack_body).not_to respond_to(:to_path)
    end

    # Le relais se ferme comme un fichier temporaire : son fil et son fichier ne survivent pas à
    # la réponse, même jamais envoyée.
    it "registers the relay with Rack::TempfileReaper" do
      relay = relay_of(7, "octets!")
      controller.relay_to_send = relay

      get :show

      expect(request.env[Rack::RACK_TEMPFILES]).to eq([relay])
    end
  end
end
