# frozen_string_literal: true

require "rails_helper"

# Un contrôleur anonyme : l'envoi s'éprouve sur ce qu'il remet à Rack, que la spec de requête ne
# voit qu'une fois le corps réassemblé.
RSpec.describe Portail::ChunkedSending, type: :controller do
  controller(ActionController::Base) do
    include Portail::ChunkedSending

    attr_accessor :file_to_send

    def index
      send_in_chunks(file_to_send, filename: "relevé.pdf", type: "application/octet-stream")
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
end
