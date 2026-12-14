# frozen_string_literal: true

require "rails_helper"

# Rien n'est bouchonné en deçà de la frontière, sauf ce que le FakeClient ne sait pas produire (le
# contenu non servi, la panne) et un amont qui servirait un télédossier hors périmètre : la trace
# s'observe dans l'historique que le fake tient, et son absence aussi.
RSpec.describe "Portail::Deliveries::Archives", type: :request do
  let(:delivery_id) { "94b1b09d-b47f-4480-9b48-93b8b36108f2" }
  let(:path) { "/teledossiers/#{delivery_id}/archive" }

  # La lecture d'un télédossier vérifie que l'organisation reçoit son flux par le portail.
  before { stub_organisation_subscriptions }

  # L'organisation de l'agent connecté, dans le vocabulaire de la gem : le fake filtre sur ce couple.
  def upstream_recipient
    build_v2_recipient(siret: ProConnectTestHelper::TEST_SIRET, code_insee: ProConnectTestHelper::TEST_INSEE_CODE)
  end

  # Deux pièces reçues, une en attente : l'archive ne doit contenir que les premières.
  def serve_delivery(client = use_hub_api_fake_client, **overrides)
    client.add_case(build_v2_delivery(id: delivery_id, recipient: upstream_recipient,
      data_package: build_v2_data_package(attachments: [
        build_v2_attachment(id: "a1111111-1111-1111-1111-111111111111", filename: "certificat.pdf", byte_size: 19),
        build_v2_attachment(id: "b2222222-2222-2222-2222-222222222222", filename: "flux.xml", byte_size: 6),
        build_v2_attachment(id: "c3333333-3333-3333-3333-333333333333", filename: "acte.pdf", state: :pending)
      ]), **overrides))
  end

  # Une pièce reçue au dépôt, une ajoutée reçue sous le même nom, une ajoutée en attente.
  def serve_delivery_with_added_pieces(client = use_hub_api_fake_client, **overrides)
    client.add_case(build_v2_delivery(id: delivery_id, recipient: upstream_recipient,
      data_package: build_v2_data_package(attachments: [
        build_v2_attachment(id: "a1111111-1111-1111-1111-111111111111", filename: "certificat.pdf", byte_size: 7)
      ]),
      events: [build_v2_event(id: "e2222222-2222-2222-2222-222222222222", event_type: :"attachment.created",
        attachments: [
          build_v2_attachment(id: "d4444444-4444-4444-4444-444444444444", filename: "certificat.pdf", byte_size: 5),
          build_v2_attachment(id: "f5555555-5555-5555-5555-555555555555", filename: "annexe.pdf", state: :pending)
        ])], **overrides))
  end

  def history(client)
    HubApiV1::V2::Delivery.find(id: delivery_id, siret: ProConnectTestHelper::TEST_SIRET,
      code_insee: ProConnectTestHelper::TEST_INSEE_CODE, client: client).events
  end

  def content_requests(client)
    client.requests.select { |request| request.path.include?("/attachments/") }
  end

  def events_requests(client) = client.requests_to("#{HubApiV1::Case::PATH}/#{delivery_id}/events")

  # rubyzip relit les noms en binaire, drapeau UTF-8 ou non.
  def entries(body)
    Zip::File.open_buffer(StringIO.new(body)).entries
      .map { |entry| [entry.name.dup.force_encoding(Encoding::UTF_8), entry.get_input_stream.read.b] }
  end

  describe "GET /teledossiers/:teledossier_id/archive" do
    # L'archive entière, sous le nom V1, jamais dans la page, hors de tout magasin. La trace part
    # signée de l'agent de la session, le nom que ProConnect a servi à la connexion.
    it "hands over a zip of the received pieces, named after the click and the number, traced once" do
      sign_in_member
      client = serve_delivery
      client.add_attachment_content(attachment_id: "a1111111-1111-1111-1111-111111111111",
        body: "%PDF-1.7\n\xFF\xFE\x00binaire".b)
      client.add_attachment_content(attachment_id: "b2222222-2222-2222-2222-222222222222", body: "<xml/>".b)
      previous_events = history(client)

      travel_to(Time.utc(2026, 9, 23, 12, 5)) { get path }

      expect(response).to have_http_status(:success)
      expect(response.headers["Content-Type"]).to eq("application/zip")
      expect(response.headers["Content-Disposition"]).to eq(
        "attachment; filename=\"20260923-14.05_DGS-CERTDC-0000000000001-01.zip\"; " \
        "filename*=UTF-8''20260923-14.05_DGS-CERTDC-0000000000001-01.zip"
      )
      expect(response.headers["Cache-Control"]).to eq("no-store")
      expect(response.headers["Content-Length"]).to eq(response.body.bytesize.to_s)
      expect(response.headers["ETag"]).to be_nil
      expect(entries(response.body)).to eq([
        ["20260923-14.05_DGS-CERTDC-0000000000001-01/certificat.pdf", "%PDF-1.7\n\xFF\xFE\x00binaire".b],
        ["20260923-14.05_DGS-CERTDC-0000000000001-01/flux.xml", "<xml/>".b]
      ])
      expect(history(client) - previous_events).to contain_exactly(have_attributes(
        event_type: :"attachment.all_downloaded", content: "20260923-14.05_DGS-CERTDC-0000000000001-01.zip",
        author: "Alex MARTIN"
      ))
    end

    # Les pièces ajoutées suivent celles du dépôt sans en écraser aucune, sous une seule trace.
    it "hands over the received pieces added by the history after those of the deposit, traced once" do
      sign_in_member
      client = serve_delivery_with_added_pieces
      client.add_attachment_content(attachment_id: "a1111111-1111-1111-1111-111111111111", body: "deposit".b)
      client.add_attachment_content(attachment_id: "d4444444-4444-4444-4444-444444444444", body: "added".b)
      previous_events = history(client)

      travel_to(Time.utc(2026, 9, 23, 12, 5)) { get path }

      expect(response).to have_http_status(:success)
      expect(entries(response.body)).to eq([
        ["20260923-14.05_DGS-CERTDC-0000000000001-01/certificat.pdf", "deposit".b],
        ["20260923-14.05_DGS-CERTDC-0000000000001-01/certificat-1.pdf", "added".b]
      ])
      expect(history(client) - previous_events).to contain_exactly(have_attributes(
        event_type: :"attachment.all_downloaded", content: "20260923-14.05_DGS-CERTDC-0000000000001-01.zip"
      ))
    end

    it "hands over a delivery whose only received piece was added" do
      sign_in_member
      use_hub_api_fake_client.add_case(build_v2_delivery(id: delivery_id, recipient: upstream_recipient,
        data_package: build_v2_data_package(attachments: []),
        events: [build_v2_event(id: "e2222222-2222-2222-2222-222222222222", event_type: :"attachment.created",
          attachments: [build_v2_attachment(id: "d4444444-4444-4444-4444-444444444444", filename: "complement.pdf")])]))

      get path

      expect(response).to have_http_status(:success)
      expect(entries(response.body).map { |name, _| File.basename(name) }).to eq(["complement.pdf"])
    end

    # Le contenu ne fait que traverser : l'archive ne survit pas à son envoi.
    it "leaves no archive behind once it is sent" do
      sign_in_member
      serve_delivery
      files = watch_tempfiles

      get path

      expect(response).to have_http_status(:success)
      expect(entries(response.body).size).to eq(2)
      expect(files).to contain_exactly(be_released)
    end

    # Une erreur après l'action, ici dans un `after_action` : le corps n'est jamais fermé, Rack
    # ferme l'archive quand même.
    it "leaves no archive behind when an error occurs after the action" do
      sign_in_member
      serve_delivery
      files = watch_tempfiles
      expect_any_instance_of(Portail::Deliveries::ArchivesController).to receive(:verify_authorized)
        .and_raise(RuntimeError, "after the action")

      expect { get path }.to raise_error(RuntimeError, "after the action")
      expect(files).to contain_exactly(be_released)
    end

    # Une requête HEAD ne remet rien : assembler l'archive la tracerait pour un agent qui ne la
    # reçoit pas.
    it "refuses a HEAD request without reading the delivery nor any piece nor writing any trace" do
      sign_in_member
      client = serve_delivery
      expect(Tempfile).not_to receive(:new)

      head path

      expect(response).to have_http_status(:method_not_allowed)
      expect(response.headers["Allow"]).to eq("GET")
      expect(response.headers["Content-Disposition"]).to be_nil
      expect(client.requests).to be_empty
    end

    it "redirects a signed-out visitor to the home page" do
      get path

      expect(response).to redirect_to(root_path)
    end

    it "renders a not found page for a delivery without any received piece, without asking for any content" do
      sign_in_member
      client = use_hub_api_fake_client
      client.add_case(build_v2_delivery(id: delivery_id, recipient: upstream_recipient,
        data_package: build_v2_data_package(attachments: [build_v2_attachment(state: :pending)])))

      get path

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_text("Page introuvable")
      expect(content_requests(client)).to be_empty
      expect(events_requests(client)).to be_empty
    end

    describe "start signal" do
      let(:token) { "0123456789abcdef0123456789abcdef" }

      def start_cookies = Array(response.headers["Set-Cookie"]).flat_map { it.split("\n") }.grep(/\Atelechargement-/)

      def serve_archive
        client = serve_delivery
        client.add_attachment_content(attachment_id: "a1111111-1111-1111-1111-111111111111",
          body: "%PDF-1.7\n\xFF\xFE\x00binaire".b)
        client.add_attachment_content(attachment_id: "b2222222-2222-2222-2222-222222222222", body: "<xml/>".b)
        client
      end

      # Même signal que la pièce seule : posé par la réponse qui remet l'archive, et elle seule.
      it "signals the start of the download to the page that asked for it" do
        sign_in_member
        serve_archive

        get path, params: {jeton: token}

        expect(response).to have_http_status(:success)
        expect(start_cookies.size).to eq(1)
        expect(start_cookies.first).to start_with("telechargement-#{token}=1;")
        expect(start_cookies.first).not_to match(/httponly/i)
      end

      it "signals nothing with a malformed token" do
        sign_in_member
        serve_archive

        get path, params: {jeton: "../#{token}"}

        expect(response).to have_http_status(:success)
        expect(start_cookies).to be_empty
      end

      it "signals nothing when the history of the delivery is full" do
        sign_in_member
        serve_archive.saturate_case(delivery_id)

        get path, params: {jeton: token}

        expect(response).to have_http_status(:conflict)
        expect(start_cookies).to be_empty
      end
    end

    it "renders a not found page when the delivery does not exist" do
      sign_in_member
      client = use_hub_api_fake_client

      get path

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_text("Page introuvable")
      expect(content_requests(client)).to be_empty
      expect(events_requests(client)).to be_empty
    end

    it "renders the same not found page for a malformed identifier, without reporting" do
      sign_in_member
      client = use_hub_api_fake_client
      expect(Rails.error).not_to receive(:report)

      get "/teledossiers/pas-un-identifiant/archive"

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_text("Page introuvable")
      expect(content_requests(client)).to be_empty
      expect(client.requests_to("#{HubApiV1::Case::PATH}/pas-un-identifiant/events")).to be_empty
    end

    it "renders a service unavailable page, untraced, when the upstream fails on the delivery" do
      sign_in_member
      client = use_hub_api_fake_client
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_raise(Portail::HubAPI::Unavailable)

      get path

      expect(response).to have_http_status(:service_unavailable)
      expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
      expect(content_requests(client)).to be_empty
      expect(events_requests(client)).to be_empty
    end

    it "sends an agent whose account carries no name back to the delivery, asking nothing of the upstream" do
      agent = sign_in_member
      agent.update!(first_name: nil, last_name: nil)
      client = serve_delivery

      get path

      expect(response).to redirect_to("/teledossiers/#{delivery_id}")
      expect(flash[:alert]).to eq("Votre compte ne porte ni prénom ni nom. Contactez le support : " \
        "l'émetteur du dossier doit pouvoir identifier qui a retiré les pièces.")
      expect(content_requests(client)).to be_empty
      expect(events_requests(client)).to be_empty
    end

    # Pas d'archive partielle : une pièce reçue que l'amont ne sert pas, et l'agent ne reçoit rien.
    it "renders the dedicated page, untraced, when the upstream serves no content for a piece" do
      sign_in_member
      client = serve_delivery
      stub_hub_api_v2_attachment_downloaded("a1111111-1111-1111-1111-111111111111", body: "%PDF-1.7\n\xFF\xFE\x00binaire".b)
      stub_hub_api_v2_attachment_unavailable("b2222222-2222-2222-2222-222222222222")
      files = watch_tempfiles
      expect(Rails.error).not_to receive(:report)

      get path

      expect(response).to have_http_status(:service_unavailable)
      expect(response.media_type).to eq("text/html")
      expect(response.headers["Content-Disposition"]).to be_nil
      page = Capybara.string(response.body)
      expect(page).to have_title("Archive non remise - HubEE", exact: true)
      expect(page).to have_css("h1", exact_text: "L'archive n'a pas pu être remise")
      expect(page).to have_css(".fr-text--lead", exact_text: "L'une des pièces reçues n'est pas disponible : " \
        "l'archive n'est remise que si elle les contient toutes. Réessayez plus tard ; si le problème persiste, " \
        "contactez le support.")
      expect(page).to have_link("Retour au télédossier", href: "/teledossiers/#{delivery_id}")
      expect(events_requests(client)).to be_empty
      expect(files).to contain_exactly(be_released)
    end

    it "renders the dedicated page, untraced, when the history of the delivery is full" do
      sign_in_member
      client = serve_delivery
      client.saturate_case(delivery_id)
      full = history(client)
      files = watch_tempfiles

      get path

      expect(response).to have_http_status(:conflict)
      expect(response.media_type).to eq("text/html")
      expect(response.headers["Content-Disposition"]).to be_nil
      page = Capybara.string(response.body)
      expect(page).to have_title("Archive non remise - HubEE", exact: true)
      expect(page).to have_css("h1", exact_text: "L'archive ne peut pas être remise")
      expect(page).to have_css(".fr-text--lead",
        exact_text: "Ce télédossier ne peut plus enregistrer d'événement. Contactez le support.")
      expect(page).to have_link("Retour au télédossier", href: "/teledossiers/#{delivery_id}")
      expect(page).to have_link("Retour à l'accueil", href: root_path)
      expect(history(client)).to eq(full)
      expect(files).to contain_exactly(be_released)
    end

    it "prefills the support mail of an unavailable archive with the delivery number, without a piece" do
      sign_in_member
      serve_delivery
      stub_hub_api_v2_attachment_downloaded("a1111111-1111-1111-1111-111111111111", body: "%PDF-1.7".b)
      stub_hub_api_v2_attachment_unavailable("b2222222-2222-2222-2222-222222222222")

      get path

      expect(response).to have_http_status(:service_unavailable)
      mail = support_mail(Capybara.string(response.body).find(".fr-text--lead").find_link("le support"))
      expect(mail[:subject]).to eq("Archive d'un télédossier indisponible")
      expect(mail[:body]).to include("Je n'arrive pas à télécharger l'archive des pièces de ce télédossier.\n")
      expect(mail[:body]).to match(/^Télédossier : \S+$/)
      expect(mail[:body]).not_to include("Pièce :")
    end

    it "prefills the support mail of a full history with the delivery number, without a piece" do
      sign_in_member
      client = serve_delivery
      client.saturate_case(delivery_id)

      get path

      expect(response).to have_http_status(:conflict)
      mail = support_mail(Capybara.string(response.body).find(".fr-text--lead").find_link("le support"))
      expect(mail[:subject]).to eq("Télédossier bloqué, limite d'événements atteinte")
      expect(mail[:body]).to match(/^Télédossier : \S+$/)
      expect(mail[:body]).not_to include("Pièce :")
    end

    it "renders a service unavailable page, untraced, when the upstream fails on a content" do
      sign_in_member
      client = serve_delivery
      stub_hub_api_v2_attachment_error("a1111111-1111-1111-1111-111111111111")
      files = watch_tempfiles

      get path

      expect(response).to have_http_status(:service_unavailable)
      expect(response.media_type).to eq("text/html")
      expect(response.headers["Content-Disposition"]).to be_nil
      expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
      expect(events_requests(client)).to be_empty
      expect(files).to contain_exactly(be_released)
    end

    it "renders a service unavailable page, untraced, when the disk of the portal is full" do
      sign_in_member
      client = serve_delivery
      files = watch_tempfiles
      expect(Zip::OutputStream).to receive(:new).and_wrap_original do |new, *args, **options|
        new.call(*args, **options).tap { |zip| expect(zip).to receive(:<<).and_raise(Errno::ENOSPC) }
      end

      get path

      expect(response).to have_http_status(:service_unavailable)
      expect(response.media_type).to eq("text/html")
      expect(response.headers["Content-Disposition"]).to be_nil
      expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
      expect(events_requests(client)).to be_empty
      expect(files).to contain_exactly(be_released)
    end

    # Chaque pièce se contrôle comme une pièce seule, de bout en bout contre le FakeClient : celle
    # du dépôt varie, celle de l'historique arrive entière. Une seule pièce incomplète, et l'agent
    # ne reçoit rien.
    context "with a deposit piece served whole or in part by the upstream" do
      def serve_archive(byte_size:, body: nil, cut_after: nil)
        client = use_hub_api_fake_client(HubApiV1::Testing::FakeClient.new(download_chunk_size: 256))
        client.add_case(build_v2_delivery(id: delivery_id, recipient: upstream_recipient,
          data_package: build_v2_data_package(attachments: [
            build_v2_attachment(id: "a1111111-1111-1111-1111-111111111111", filename: "certificat.pdf", byte_size: byte_size)
          ]),
          events: [build_v2_event(id: "e2222222-2222-2222-2222-222222222222", event_type: :"attachment.created",
            attachments: [build_v2_attachment(id: "d4444444-4444-4444-4444-444444444444", filename: "complement.pdf")])]))
        client.add_attachment_content(attachment_id: "a1111111-1111-1111-1111-111111111111", body: body) if body
        client.interrupt_next_download(after_bytes: cut_after) if cut_after
        client
      end

      {
        "received whole" => {byte_size: 1024},
        "announced and received empty" => {byte_size: 0, body: ""}
      }.each do |situation, piece|
        it "hands over the archive with a piece #{situation}, traced, leaving no file behind" do
          sign_in_member
          client = serve_archive(**piece)
          files = watch_tempfiles
          expect(Rails.error).not_to receive(:report)

          get path

          expect(response).to have_http_status(:success)
          expect(entries(response.body).map { |name, body| [File.basename(name), body.bytesize] })
            .to eq([["certificat.pdf", piece[:byte_size]], ["complement.pdf", 1024]])
          expect(events_requests(client)).not_to be_empty
          expect(files).to contain_exactly(be_released)
        end
      end

      {
        "without size" => {byte_size: nil},
        "with a negative size" => {byte_size: -1},
        "of another size than announced" => {byte_size: 1024, body: "x" * 1000},
        "cut before the first block" => {byte_size: 1024, cut_after: 0},
        "cut in the middle" => {byte_size: 1024, cut_after: 512},
        "cut just before the end" => {byte_size: 1024, cut_after: 1023},
        # Tous les octets, puis la coupure : la taille seule ne la trahit pas.
        "cut after the last byte" => {byte_size: 1024, cut_after: 1024, reason: :transfer_interrupted}
      }.each do |situation, piece|
        it "renders the dedicated page for a piece #{situation}, reported, untraced, leaving no file behind" do
          sign_in_member
          client = serve_archive(**piece.except(:reason))
          files = watch_tempfiles
          # `hash_including` : le contexte entier est éprouvé à la frontière.
          expect(Rails.error).to receive(:report).with(an_instance_of(Portail::HubAPI::IncompleteContent),
            handled: true, context: hash_including(delivery_id: delivery_id,
              attachment_id: "a1111111-1111-1111-1111-111111111111", **piece.slice(:reason)))

          get path

          expect(response).to have_http_status(:service_unavailable)
          expect(response.headers["Content-Disposition"]).to be_nil
          page = Capybara.string(response.body)
          expect(page).to have_css("h1", exact_text: "L'archive n'a pas pu être remise")
          expect(page).to have_link("Retour au télédossier", href: "/teledossiers/#{delivery_id}")
          expect(events_requests(client)).to be_empty
          expect(files).to contain_exactly(be_released)
        end
      end
    end

    # La matrice rôle × habilitation, sur l'archive et non déduite du détail : c'est ici que les
    # octets partiraient. Le refus tombe avant tout appel de contenu, et rien n'est tracé.
    context "reading perimeter" do
      # La même page qu'un télédossier inexistant : distinguer les deux révélerait son existence.
      def expect_a_not_found_page(client)
        get path

        expect(response).to have_http_status(:not_found)
        expect(Capybara.string(response.body)).to have_text("Page introuvable")
        expect(content_requests(client)).to be_empty
        expect(events_requests(client)).to be_empty
      end

      def expect_the_archive_to_be_served
        get path

        expect(response).to have_http_status(:success)
        expect(response.media_type).to eq("application/zip")
        expect(entries(response.body).map { |name, _| File.basename(name) }).to eq(%w[certificat.pdf certificat-1.pdf])
      end

      it "serves the archive of a delivery on a data stream the member is habilitated to" do
        sign_in_member(data_stream_codes: ["CERTDC"])
        serve_delivery_with_added_pieces

        expect_the_archive_to_be_served
      end

      it "refuses the archive of a delivery of a data stream the organisation receives through the API" do
        sign_in_member(data_stream_codes: ["CERTDC"])
        expect_organisation_subscriptions("CERTDC" => "api")
        client = serve_delivery_with_added_pieces

        expect_a_not_found_page(client)
      end

      # Seul le journal distingue un refus d'une inexistence : il laisse voir un agent qui forge
      # des adresses, sur le canal CSIRT.
      it "refuses a member on a delivery outside their habilitations, logs and alerts" do
        agent = sign_in_member(data_stream_codes: ["AEC"])
        client = serve_delivery_with_added_pieces
        expect(Sentry).to receive(:capture_message).with(
          "Accès refusé hors périmètre sur #{path}", level: :warning, extra: hash_including(agent_id: agent.id)
        )

        events = capture_semantic_logger_events { expect_a_not_found_page(client) }

        expect(events).to include(be_a_semantic_logger_event(
          level: :info, message: "Décision d'accès",
          payload_includes: {event: "Portail::Access::Refusal", reason: :out_of_perimeter, path: path,
                             agent_id: agent.id}
        ))
      end

      it "serves any delivery of their organisation to a local administrator without habilitation" do
        sign_in_local_administrator
        serve_delivery_with_added_pieces

        expect_the_archive_to_be_served
      end

      it "serves the archive inside the habilitations of a local administrator" do
        sign_in_local_administrator(data_stream_codes: ["CERTDC"])
        serve_delivery_with_added_pieces

        expect_the_archive_to_be_served
      end

      it "refuses a local administrator on a delivery outside their habilitations" do
        sign_in_local_administrator(data_stream_codes: ["AEC"])

        expect_a_not_found_page(serve_delivery_with_added_pieces)
      end

      it "refuses a delivery in a state the portal does not serve" do
        sign_in_member(data_stream_codes: ["CERTDC"])

        expect_a_not_found_page(serve_delivery_with_added_pieces(state: :integration_error))
      end

      # La requête amont porte déjà l'organisation ; ceci vérifie que l'amont l'a respectée, pour
      # les deux rôles.
      it "refuses a member on a delivery the upstream served for another organisation" do
        sign_in_member(data_stream_codes: ["CERTDC"])
        client = use_hub_api_fake_client
        expect(Portail::HubAPI::Deliveries).to receive(:find)
          .and_return(build(:portail_delivery, :of_another_organisation))

        expect_a_not_found_page(client)
      end

      it "refuses a local administrator on a delivery the upstream served for another organisation" do
        sign_in_local_administrator
        client = use_hub_api_fake_client
        expect(Portail::HubAPI::Deliveries).to receive(:find)
          .and_return(build(:portail_delivery, :of_another_organisation))

        expect_a_not_found_page(client)
      end
    end
  end
end
