# frozen_string_literal: true

require "rails_helper"

# Ces exemples bouchonnent Portail::HubAPI et construisent des Portail::Delivery, sauf la pièce
# reçue entière ou en partie, de bout en bout contre le FakeClient. La traduction de la gem est
# éprouvée dans les specs de la frontière, la chaîne entière dans Cucumber.
RSpec.describe "Portail::Attachments", type: :request do
  let(:delivery_id) { "94b1b09d-b47f-4480-9b48-93b8b36108f2" }
  let(:attachment_id) { "a1111111-1111-1111-1111-111111111111" }
  let(:path) { "/teledossiers/#{delivery_id}/pieces/#{attachment_id}" }

  # La lecture d'un télédossier vérifie que l'organisation reçoit son flux par le portail.
  before { stub_organisation_subscriptions }

  # Ce que rend la frontière : la pièce dans un fichier sans nom, rembobiné.
  def piece_file(content)
    Tempfile.new("piece", binmode: true).tap do |file|
      file.unlink
      file.write(content)
      file.rewind
    end
  end

  describe "GET /teledossiers/:teledossier_id/pieces/:id" do
    # Le fichier tel quel, sous son nom d'origine, et jamais dans la page : un type neutre et
    # `attachment`, quel que soit le type que l'amont annonce. Aucun magasin sur le chemin.
    it "serves a received piece under its original filename, as a download, out of any store" do
      agent = sign_in_member
      link = Membership.find_by!(agent: agent).organization_link
      delivery = build(:portail_delivery)
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery)
      # La récupération part signée de l'agent de la session — le nom que ProConnect a servi à la
      # connexion — et bornée au périmètre de son rattachement : la chaîne entière, du cookie
      # jusqu'à la frontière.
      expect(Portail::HubAPI::Attachments).to receive(:download)
        .with(delivery: delivery, attachment: delivery.attachments.first, filename: "certificat.pdf",
          author: "Alex MARTIN", siret: link.siret, insee_code: link.insee_code)
        .and_return(piece_file("%PDF-1.7\n\xFF\xFE\x00binaire".b))

      get path

      expect(response).to have_http_status(:success)
      expect(response.body.b).to eq("%PDF-1.7\n\xFF\xFE\x00binaire".b)
      expect(response.media_type).to eq("application/octet-stream")
      expect(response.headers["Content-Disposition"]).to start_with("attachment;")
      expect(response.headers["Content-Disposition"]).to include('filename="certificat.pdf"')
      expect(response.headers["Content-Length"]).to eq("19")
      expect(response.headers["Cache-Control"]).to eq("no-store")
      expect(response.headers["ETag"]).to be_nil
    end

    describe "start signal" do
      let(:token) { "0123456789abcdef0123456789abcdef" }

      def start_cookies = Array(response.headers["Set-Cookie"]).flat_map { it.split("\n") }.grep(/\Atelechargement-/)

      def serve_piece
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
        expect(Portail::HubAPI::Attachments).to receive(:download).and_return(piece_file("%PDF-1.7".b))
      end

      # La page qui a demandé la pièce guette ce cookie pour savoir que le fichier part : lisible
      # par elle, donc sans HttpOnly, et bref.
      it "signals the start of the download to the page that asked for it" do
        sign_in_member
        serve_piece

        get path, params: {jeton: token}

        expect(response).to have_http_status(:success)
        expect(start_cookies.size).to eq(1)
        cookie = start_cookies.first
        expect(cookie).to start_with("telechargement-#{token}=1;")
        expect(cookie).to include("path=/")
        expect(cookie).to match(/samesite=lax/i)
        expect(cookie).to match(/expires=/i)
        expect(cookie).not_to match(/httponly/i)
      end

      it "signals nothing without a token or with a malformed one" do
        sign_in_member

        [nil, "abc", "0123456789abcdef0123456789abcdeg", "#{token}0"].each do |candidate|
          serve_piece
          get path, params: {jeton: candidate}.compact

          expect(response).to have_http_status(:success)
          expect(start_cookies).to be_empty, candidate.inspect
        end
      end

      it "signals nothing when the download is refused" do
        agent = sign_in_member
        refusals = {
          "a delivery that does not exist" => -> { expect(Portail::HubAPI::Deliveries).to receive(:find).and_raise(Portail::HubAPI::NotFound) },
          "a full history" => -> {
            expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
            expect(Portail::HubAPI::Attachments).to receive(:download).and_raise(Portail::HubAPI::EventLimitReached)
          },
          "an upstream failure" => -> { expect(Portail::HubAPI::Deliveries).to receive(:find).and_raise(Portail::HubAPI::Unavailable) },
          "an account without a name" => -> {
            agent.update!(first_name: nil, last_name: nil)
            expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
          }
        }

        refusals.each do |refusal, arrange|
          arrange.call
          get path, params: {jeton: token}

          expect(response).not_to have_http_status(:success), refusal
          expect(start_cookies).to be_empty, refusal
        end
      end
    end

    # Le contenu ne fait que traverser : le fichier ne survit pas à son envoi.
    it "leaves no file behind once the piece is sent" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
      file = piece_file("octets".b)
      expect(Portail::HubAPI::Attachments).to receive(:download).and_return(file)

      get path

      expect(response).to have_http_status(:success)
      expect(response.body).to eq("octets")
      expect(file).to be_released
    end

    # Une erreur après l'action, ici dans un `after_action` : le corps n'est jamais fermé, Rack
    # ferme le fichier quand même.
    it "leaves no file behind when an error occurs after the action" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
      file = piece_file("octets".b)
      expect(Portail::HubAPI::Attachments).to receive(:download).and_return(file)
      expect_any_instance_of(Portail::AttachmentsController).to receive(:verify_authorized)
        .and_raise(RuntimeError, "after the action")

      expect { get path }.to raise_error(RuntimeError, "after the action")
      expect(file).to be_released
    end

    # Une requête HEAD ne remet rien : lire la pièce la tracerait pour un agent qui ne la reçoit pas.
    it "refuses a HEAD request without reading the piece nor writing any trace" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).not_to receive(:find)
      expect(Portail::HubAPI::Attachments).not_to receive(:download)

      head path

      expect(response).to have_http_status(:method_not_allowed)
      expect(response.headers["Allow"]).to eq("GET")
      expect(response.headers["Content-Disposition"]).to be_nil
    end

    it "redirects a signed-out visitor to the home page" do
      get path

      expect(response).to redirect_to(root_path)
    end

    # Le nom arrive verbatim du partenaire et finit sur le disque de l'agent : seul le dernier
    # segment survit, antislash compris, sans caractère de contrôle. Le modèle, lui, garde le nom
    # brut : c'est la clé d'appariement de la lecture V1.
    it "hands the agent the last segment of the filename, control characters stripped" do
      sign_in_member
      attachment = build(:portail_attachment, filename: "..\\..\\/tmp/rap\r\nport.pdf")
      expect(Portail::HubAPI::Deliveries).to receive(:find)
        .and_return(build(:portail_delivery, attachments: [attachment]))
      expect(Portail::HubAPI::Attachments).to receive(:download).and_return(piece_file("octets".b))

      get path

      expect(response).to have_http_status(:success)
      expect(response.headers["Content-Disposition"]).to eq(
        "attachment; filename=\"rapport.pdf\"; filename*=UTF-8''rapport.pdf"
      )
    end

    # Un octet nul ferait lever la réduction au dernier segment : il part avant.
    it "survives a null byte in the filename" do
      sign_in_member
      attachment = build(:portail_attachment, filename: "rap\u0000port.pdf")
      expect(Portail::HubAPI::Deliveries).to receive(:find)
        .and_return(build(:portail_delivery, attachments: [attachment]))
      expect(Portail::HubAPI::Attachments).to receive(:download).and_return(piece_file("octets".b))

      get path

      expect(response).to have_http_status(:success)
      expect(response.headers["Content-Disposition"]).to eq(
        "attachment; filename=\"rapport.pdf\"; filename*=UTF-8''rapport.pdf"
      )
    end

    # Une inversion de sens d'écriture ferait lire « rapportexe.pdf » pour un fichier « .exe ».
    it "strips the Unicode formatting characters that could disguise the extension" do
      sign_in_member
      attachment = build(:portail_attachment, filename: "rapport\u202Efdp.exe")
      expect(Portail::HubAPI::Deliveries).to receive(:find)
        .and_return(build(:portail_delivery, attachments: [attachment]))
      expect(Portail::HubAPI::Attachments).to receive(:download).and_return(piece_file("octets".b))

      get path

      expect(response).to have_http_status(:success)
      expect(response.headers["Content-Disposition"]).to eq(
        "attachment; filename=\"rapportfdp.exe\"; filename*=UTF-8''rapportfdp.exe"
      )
    end

    # Le nom d'origine part intact dans la forme UTF-8 de l'en-tête, la seule que lisent les
    # navigateurs actuels ; la forme ASCII est translittérée, un signe inconnu devenant « ? ».
    it "keeps an accented filename intact in the UTF-8 form of the header" do
      sign_in_member
      attachment = build(:portail_attachment, filename: "décision n°1.pdf")
      expect(Portail::HubAPI::Deliveries).to receive(:find)
        .and_return(build(:portail_delivery, attachments: [attachment]))
      expect(Portail::HubAPI::Attachments).to receive(:download).and_return(piece_file("octets".b))

      get path

      expect(response).to have_http_status(:success)
      expect(response.headers["Content-Disposition"]).to eq(
        "attachment; filename=\"decision n%3F1.pdf\"; filename*=UTF-8''d%C3%A9cision%20n%C2%B01.pdf"
      )
    end

    it "falls back to a neutral filename when nothing of the original survives" do
      sign_in_member
      attachment = build(:portail_attachment, filename: "..")
      expect(Portail::HubAPI::Deliveries).to receive(:find)
        .and_return(build(:portail_delivery, attachments: [attachment]))
      expect(Portail::HubAPI::Attachments).to receive(:download).and_return(piece_file("octets".b))

      get path

      expect(response).to have_http_status(:success)
      expect(response.headers["Content-Disposition"]).to eq(
        "attachment; filename=\"piece\"; filename*=UTF-8''piece"
      )
    end

    # Ce que le télédossier ne porte pas ne part jamais vers l'amont : la pièce se cherche dans
    # l'inventaire déjà servi, avant toute autorisation. L'identifiant en champ, avec son motif.
    it "renders a not found page for a piece the delivery does not carry, logged, without calling the upstream" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
      expect(Portail::HubAPI::Attachments).not_to receive(:download)

      events = capture_semantic_logger_events do
        get "/teledossiers/#{delivery_id}/pieces/c3333333-3333-3333-3333-333333333333"
      end

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_text("Page introuvable")
      expect(events).to include(be_a_semantic_logger_event(
        level: :info, message: "Pièce non livrable",
        payload_includes: {delivery_id: delivery_id, id: "c3333333-3333-3333-3333-333333333333", reason: :unknown}
      ))
    end

    it "renders a not found page for a piece that is not received, without calling the upstream" do
      sign_in_member
      attachment = build(:portail_attachment, state: "pending")
      expect(Portail::HubAPI::Deliveries).to receive(:find)
        .and_return(build(:portail_delivery, attachments: [attachment]))
      expect(Portail::HubAPI::Attachments).not_to receive(:download)

      get path

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_text("Page introuvable")
    end

    # Une pièce ajoutée en cours d'instruction vit sur son événement, que l'adresse ne nomme pas :
    # le télédossier lu la retrouve, et la frontière amont choisit sa route.
    it "serves a received piece added by an event through the same address as a deposit piece" do
      agent = sign_in_member
      link = Membership.find_by!(agent: agent).organization_link
      piece = build(:portail_attachment, id: "b1111111-1111-1111-1111-111111111111", filename: "complement.pdf")
      delivery = build(:portail_delivery, attachments: [],
        events: [build(:portail_event, id: "e2222222-2222-2222-2222-222222222222",
          event_type: "attachment.created", metadata: {}, attachments: [piece])])
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery)
      expect(Portail::HubAPI::Attachments).to receive(:download)
        .with(delivery: delivery, attachment: piece, filename: "complement.pdf", author: "Alex MARTIN",
          siret: link.siret, insee_code: link.insee_code)
        .and_return(piece_file("octets".b))

      get "/teledossiers/#{delivery_id}/pieces/#{piece.id}"

      expect(response).to have_http_status(:success)
      expect(response.body).to eq("octets")
      expect(response.headers["Content-Disposition"]).to include('filename="complement.pdf"')
    end

    %w[pending corrupted rejected deleted quarantined].each do |state|
      it "renders a not found page for a #{state} piece added by an event, without calling the upstream" do
        sign_in_member
        piece = build(:portail_attachment, id: "b1111111-1111-1111-1111-111111111111", state: state)
        expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(
          build(:portail_delivery, attachments: [], events: [build(:portail_event, attachments: [piece])])
        )
        expect(Portail::HubAPI::Attachments).not_to receive(:download)

        events = capture_semantic_logger_events { get "/teledossiers/#{delivery_id}/pieces/#{piece.id}" }

        expect(response).to have_http_status(:not_found)
        expect(Capybara.string(response.body)).to have_text("Page introuvable")
        expect(events).to include(be_a_semantic_logger_event(
          level: :info, message: "Pièce non livrable",
          payload_includes: {delivery_id: delivery_id, id: piece.id, reason: :not_received}
        ))
      end
    end

    # Les identifiants viennent de l'URL et finissent au journal, en champs, avec le motif.
    it "logs a piece that cannot be delivered as fields" do
      sign_in_member
      attachment = build(:portail_attachment, state: "rejected")
      expect(Portail::HubAPI::Deliveries).to receive(:find)
        .and_return(build(:portail_delivery, attachments: [attachment]))

      events = capture_semantic_logger_events { get path }

      expect(response).to have_http_status(:not_found)
      expect(events).to include(be_a_semantic_logger_event(
        level: :info, message: "Pièce non livrable",
        payload_includes: {delivery_id: delivery_id, id: attachment_id, reason: :not_received}
      ))
    end

    it "renders a not found page when the delivery does not exist" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_raise(Portail::HubAPI::NotFound)
      expect(Portail::HubAPI::Attachments).not_to receive(:download)

      get path

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_text("Page introuvable")
    end

    # L'inventaire dit reçue, l'amont dit non : l'inventaire a vieilli entre la page et le clic.
    it "renders a not found page when the upstream no longer serves a piece the inventory carries" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
      expect(Portail::HubAPI::Attachments).to receive(:download).and_raise(Portail::HubAPI::NotFound)

      get path

      expect(response).to have_http_status(:not_found)
      expect(Capybara.string(response.body)).to have_text("Page introuvable")
    end

    it "renders a service unavailable page when the upstream fails on the delivery" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_raise(Portail::HubAPI::Unavailable)

      get path

      expect(response).to have_http_status(:service_unavailable)
      expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
    end

    it "renders a dedicated page for an agent whose account carries no name" do
      agent = sign_in_member
      agent.update!(first_name: nil, last_name: nil)
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
      expect(Portail::HubAPI::Attachments).not_to receive(:download)

      get path

      expect(response).to redirect_to("/teledossiers/#{delivery_id}")
      expect(flash[:alert]).to eq("Votre compte ne porte ni prénom ni nom. Contactez le support : " \
        "l'émetteur du dossier doit pouvoir identifier qui a retiré la pièce.")
    end

    # Ni introuvable ni en panne : le dossier est plein, la pièce n'est pas remise et réessayer
    # n'y changera rien. Une page à part, parce que l'agent n'a pas la même chose à en conclure.
    it "renders a dedicated page when the history of the delivery is full" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
      expect(Portail::HubAPI::Attachments).to receive(:download)
        .and_raise(Portail::HubAPI::EventLimitReached)

      get path

      expect(response).to have_http_status(:conflict)
      expect(response.media_type).to eq("text/html")
      expect(response.headers["Content-Disposition"]).to be_nil
      page = Capybara.string(response.body)
      expect(page).to have_title("Pièce non remise - HubEE", exact: true)
      expect(page).to have_css("h1", exact_text: "Cette pièce ne peut pas être remise")
      expect(page).to have_css(".fr-text--lead",
        exact_text: "Ce télédossier ne peut plus enregistrer d'événement. Contactez le support.")
      # L'agent venait d'un télédossier : le retour le ramène là, l'accueil ne vient qu'après.
      expect(page).to have_link("Retour au télédossier", href: "/teledossiers/#{delivery_id}")
      expect(page).to have_link("Retour à l'accueil", href: root_path)
    end

    it "renders a service unavailable page when the upstream fails on the content" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
      expect(Portail::HubAPI::Attachments).to receive(:download).and_raise(Portail::HubAPI::Unavailable)

      get path

      expect(response).to have_http_status(:service_unavailable)
      expect(response.media_type).to eq("text/html")
      expect(response.headers["Content-Disposition"]).to be_nil
      expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
    end

    # L'amont n'a pas servi le contenu sans dire pourquoi : l'agent voit la pièce à l'inventaire,
    # « introuvable » contredirait son écran et « service en panne » serait faux, l'amont a
    # répondu. Une page qui dit ce qu'on sait, et le ramène au télédossier.
    it "renders a dedicated page when the upstream serves no content for the piece" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
      expect(Portail::HubAPI::Attachments).to receive(:download)
        .and_raise(Portail::HubAPI::ContentUnavailable)

      get path

      expect(response).to have_http_status(:service_unavailable)
      expect(response.media_type).to eq("text/html")
      expect(response.headers["Content-Disposition"]).to be_nil
      page = Capybara.string(response.body)
      expect(page).to have_title("Pièce non remise - HubEE", exact: true)
      expect(page).to have_css("h1", exact_text: "Cette pièce n'a pas pu être remise")
      expect(page).to have_css(".fr-text--lead", exact_text: "Le télédossier la référence, mais son contenu " \
        "n'est pas disponible. Réessayez plus tard ; si le problème persiste, contactez le support.")
      expect(page).to have_link("Retour au télédossier", href: "/teledossiers/#{delivery_id}")
      expect(page).to have_no_text("momentanément indisponible")
    end

    it "prefills the support mail of an unavailable attachment with the delivery number and file name" do
      agent = sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
      expect(Portail::HubAPI::Attachments).to receive(:download).and_raise(Portail::HubAPI::ContentUnavailable)

      get path

      expect(response).to have_http_status(:service_unavailable)
      mail = support_mail(Capybara.string(response.body).find(".fr-text--lead").find_link("le support"))
      expect(mail[:subject]).to eq("Pièce d'un télédossier indisponible")
      expect(mail[:body]).to include("Je n'arrive pas à télécharger une pièce de ce télédossier.\n")
      expect(mail[:body]).to include("Adresse de connexion : #{agent.email}\n" \
        "Organisation : SIRET 99999999911111, code guichet 00001\n" \
        "Télédossier : DGS-CERTDC-0000000000001-01\nPièce : certificat.pdf\n")
      expect(mail[:body]).to include("Référence : #{response.headers["X-Request-Id"]}\n")
    end

    it "prefills the support mail of a full history with the delivery number and file name" do
      sign_in_member
      expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(build(:portail_delivery))
      expect(Portail::HubAPI::Attachments).to receive(:download).and_raise(Portail::HubAPI::EventLimitReached)

      get path

      expect(response).to have_http_status(:conflict)
      mail = support_mail(Capybara.string(response.body).find(".fr-text--lead").find_link("le support"))
      expect(mail[:subject]).to eq("Télédossier bloqué, limite d'événements atteinte")
      expect(mail[:body]).to include("Télédossier : DGS-CERTDC-0000000000001-01\nPièce : certificat.pdf\n")
    end

    # La référence est celle du téléchargement refusé, pas celle du détail où l'alerte s'affiche.
    it "links the unknown author alert to a prefilled mail after the redirect" do
      agent = sign_in_member
      agent.update!(first_name: nil, last_name: nil)
      stub_data_stream
      expect(Portail::HubAPI::Deliveries).to receive(:find).twice.and_return(build(:portail_delivery))
      get path
      refused_request_id = response.headers["X-Request-Id"]

      follow_redirect!

      expect(response).to have_http_status(:success)
      alert = Capybara.string(response.body).find(".fr-alert--error[role='alert']")
      expect(alert).to have_text("Votre compte ne porte ni prénom ni nom. Contactez le support")
      mail = support_mail(alert.find_link("Écrire au support"))
      expect(mail[:subject]).to eq("Compte sans prénom ni nom")
      expect(mail[:body]).to include("Mon compte ne porte ni prénom ni nom : je ne peux pas agir sur ce télédossier.\n")
      expect(mail[:body]).to include("Adresse de connexion : #{agent.email}\n")
      expect(mail[:body]).to include("Télédossier : DGS-CERTDC-0000000000001-01\nPièce : certificat.pdf\n")
      expect(mail[:body]).to include("Référence : #{refused_request_id}\n")
    end

    # La matrice rôle × habilitation, sur la pièce et non déduite du détail : c'est ici que les
    # octets partiraient. Le refus tombe avant tout appel de contenu.
    {
      "a deposit piece" => ->(code, **attributes) { build(:portail_delivery, data_stream_code: code, **attributes) },
      "a piece added by an event" => lambda { |code, **attributes|
        build(:portail_delivery, data_stream_code: code, attachments: [], **attributes,
          events: [build(:portail_event, id: "e2222222-2222-2222-2222-222222222222",
            event_type: "attachment.created", metadata: {}, attachments: [build(:portail_attachment, id: "a1111111-1111-1111-1111-111111111111")])])
      }
    }.each do |kind, delivery_for|
      context "reading perimeter of #{kind}" do
        define_method(:delivery_on) { |code, **attributes| instance_exec(code, **attributes, &delivery_for) }

        # La même page qu'une pièce inexistante : distinguer les deux révélerait l'existence d'une
        # télédossier hors périmètre.
        def expect_a_not_found_page
          expect(Portail::HubAPI::Attachments).not_to receive(:download)

          get path

          expect(response).to have_http_status(:not_found)
          expect(Capybara.string(response.body)).to have_text("Page introuvable")
          expect(Capybara.string(response.body)).to have_no_text("DGS-CERTDC-0000000000001-01")
        end

        # Seul le journal sépare un refus d'une pièce introuvable : sans lui, une pièce que la
        # recherche perdrait passerait pour refusée.
        def expect_a_refusal
          events = capture_semantic_logger_events { expect_a_not_found_page }

          expect(events).to include(be_a_semantic_logger_event(
            level: :info, message: "Décision d'accès",
            payload_includes: {event: "Portail::Access::Refusal", reason: :out_of_perimeter, path: path}
          ))
        end

        def expect_the_piece_to_be_served
          expect(Portail::HubAPI::Attachments).to receive(:download).and_return(piece_file("octets".b))

          get path

          expect(response).to have_http_status(:success)
          expect(response.body).to eq("octets")
        end

        it "serves a piece of a delivery on a data stream the member is habilitated to" do
          sign_in_member(data_stream_codes: ["CERTDC"])
          expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))

          expect_the_piece_to_be_served
        end

        # Seul le journal distingue un refus d'une inexistence, et c'est lui qui laisse voir un
        # agent qui forge des adresses. Éprouvé jusqu'à l'appel au logger, sur le canal CSIRT.
        it "refuses a member on a piece outside their habilitations, logs and alerts" do
          agent = sign_in_member(data_stream_codes: ["AEC"])
          expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))
          expect(Sentry).to receive(:capture_message).with(
            "Accès refusé hors périmètre sur #{path}",
            level: :warning, extra: hash_including(agent_id: agent.id)
          )

          events = capture_semantic_logger_events { expect_a_not_found_page }

          membership = Membership.find_by!(agent: agent)
          expect(events).to include(be_a_semantic_logger_event(
            level: :info, message: "Décision d'accès",
            payload_includes: {
              event: "Portail::Access::Refusal", reason: :out_of_perimeter, path: path,
              agent_id: agent.id, membership_id: membership.id, ip_address: "127.0.0.1"
            }
          ))
        end

        # L'accès à une pièce est celui de son télédossier : un état non servi ferme aussi les octets.
        it "refuses a piece of a delivery in a state the portal does not serve" do
          sign_in_member(data_stream_codes: ["CERTDC"])
          expect(Portail::HubAPI::Deliveries).to receive(:find)
            .and_return(delivery_on("CERTDC", state: "integration_error"))

          expect_a_refusal
        end

        # L'accès à une pièce est celui de son télédossier : un flux reçu par l'API ferme aussi les octets.
        it "refuses a piece of a delivery of a data stream the organisation receives through the API" do
          sign_in_member(data_stream_codes: ["CERTDC"])
          expect_organisation_subscriptions("CERTDC" => "api")
          expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))

          expect_a_refusal
        end

        # La requête amont porte déjà l'organisation ; ceci vérifie que l'amont l'a respectée.
        it "refuses a piece of a delivery the upstream served for another organisation" do
          sign_in_member(data_stream_codes: ["CERTDC"])
          expect(Portail::HubAPI::Deliveries).to receive(:find)
            .and_return(delivery_on("CERTDC", recipient: build(:portail_organization, :of_another_organisation)))

          expect_a_refusal
        end

        it "refuses a local administrator on a piece of a delivery served for another organisation" do
          sign_in_local_administrator
          expect(Portail::HubAPI::Deliveries).to receive(:find)
            .and_return(delivery_on("CERTDC", recipient: build(:portail_organization, :of_another_organisation)))

          expect_a_refusal
        end

        it "serves any piece of their organisation to a local administrator without habilitation" do
          sign_in_local_administrator
          expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))

          expect_the_piece_to_be_served
        end

        it "serves a piece inside the habilitations of a local administrator" do
          sign_in_local_administrator(data_stream_codes: ["CERTDC"])
          expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))

          expect_the_piece_to_be_served
        end

        it "refuses a local administrator on a piece outside their habilitations" do
          sign_in_local_administrator(data_stream_codes: ["AEC"])
          expect(Portail::HubAPI::Deliveries).to receive(:find).and_return(delivery_on("CERTDC"))

          expect_a_refusal
        end
      end
    end

    # Une pièce reçue entière ou en partie, de bout en bout contre le FakeClient : la trace
    # s'observe dans ses requêtes, et son absence aussi. Le fake sert la taille qu'il annonce,
    # 1024 octets par défaut, et l'inventaire du portail la reprend.
    whole_pieces = {
      "received whole" => {byte_size: 1024},
      "announced and received empty" => {byte_size: 0, body: ""}
    }
    incomplete_pieces = {
      "without size" => {byte_size: nil},
      "with a negative size" => {byte_size: -1},
      "of another size than announced" => {byte_size: 1024, body: "x" * 1000},
      "cut before the first block" => {byte_size: 1024, cut_after: 0},
      "cut in the middle" => {byte_size: 1024, cut_after: 512},
      "cut just before the end" => {byte_size: 1024, cut_after: 1023},
      # Tous les octets, puis la coupure : la taille seule ne la trahit pas.
      "cut after the last byte" => {byte_size: 1024, cut_after: 1024, reason: :transfer_interrupted}
    }
    {
      "a deposit piece" => ->(piece) { {data_package: build_v2_data_package(attachments: [piece])} },
      "a piece added by an event" => lambda { |piece|
        {data_package: build_v2_data_package(attachments: []),
         events: [build_v2_event(id: "e2222222-2222-2222-2222-222222222222", event_type: :"attachment.created",
           attachments: [piece])]}
      }
    }.each do |kind, placement|
      context "with #{kind} served by the upstream" do
        define_method(:placed) { |piece| instance_exec(piece, &placement) }

        def serve_piece(byte_size:, body: nil, cut_after: nil)
          client = use_hub_api_fake_client(HubApiV1::Testing::FakeClient.new(download_chunk_size: 256))
          client.add_case(build_v2_delivery(id: delivery_id,
            recipient: build_v2_recipient(siret: ProConnectTestHelper::TEST_SIRET,
              code_insee: ProConnectTestHelper::TEST_INSEE_CODE),
            **placed(build_v2_attachment(id: attachment_id, byte_size: byte_size))))
          client.add_attachment_content(attachment_id: attachment_id, body: body) if body
          client.interrupt_next_download(after_bytes: cut_after) if cut_after
          client
        end

        def trace_requests(client) = client.requests_to("#{HubApiV1::Case::PATH}/#{delivery_id}/events")

        whole_pieces.each do |situation, piece|
          it "hands over a piece #{situation}, traced, leaving no file behind" do
            sign_in_member
            client = serve_piece(**piece)
            files = watch_tempfiles
            expect(Rails.error).not_to receive(:report)

            get path

            expect(response).to have_http_status(:success)
            expect(response.body.b).to eq(piece.fetch(:body) { attachment_body_for(build_v2_attachment(id: attachment_id)) })
            expect(trace_requests(client)).not_to be_empty
            expect(files).to contain_exactly(be_released)
          end
        end

        incomplete_pieces.each do |situation, piece|
          it "renders the dedicated page for a piece #{situation}, reported, untraced, leaving no file behind" do
            sign_in_member
            client = serve_piece(**piece.except(:reason))
            files = watch_tempfiles
            # `hash_including` : le contexte entier est éprouvé à la frontière.
            expect(Rails.error).to receive(:report).with(an_instance_of(Portail::HubAPI::IncompleteContent),
              handled: true,
              context: hash_including(delivery_id: delivery_id, attachment_id: attachment_id, **piece.slice(:reason)))

            get path

            expect(response).to have_http_status(:service_unavailable)
            expect(response.headers["Content-Disposition"]).to be_nil
            page = Capybara.string(response.body)
            expect(page).to have_css("h1", exact_text: "Cette pièce n'a pas pu être remise")
            expect(page).to have_link("Retour au télédossier", href: "/teledossiers/#{delivery_id}")
            expect(trace_requests(client)).to be_empty
            expect(files).to contain_exactly(be_released)
          end
        end

        # Le disque se remplit sur un bloc, ou au vidage du dernier resté dans le tampon de Ruby.
        {"a block" => :write, "the last block" => :rewind}.each do |step, method|
          it "renders a service unavailable page, untraced, when the disk is full on #{step}" do
            sign_in_member
            client = serve_piece(byte_size: 1024)
            files = []
            expect(Tempfile).to receive(:new).and_wrap_original do |new, *args, **options|
              new.call(*args, **options).tap do |file|
                expect(file).to receive(method).and_raise(Errno::ENOSPC)
                files << file
              end
            end
            expect(Rails.error).to receive(:report).with(instance_of(Errno::ENOSPC), handled: true)

            get path

            expect(response).to have_http_status(:service_unavailable)
            expect(response.media_type).to eq("text/html")
            expect(response.headers["Content-Disposition"]).to be_nil
            expect(Capybara.string(response.body)).to have_text("momentanément indisponible")
            expect(trace_requests(client)).to be_empty
            expect(files).to contain_exactly(be_released)
          end
        end
      end
    end
  end
end
