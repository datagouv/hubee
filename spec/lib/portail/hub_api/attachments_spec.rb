# frozen_string_literal: true

require "rails_helper"

# La frontière avec la gem pour le contenu des pièces : les octets ET la trace de leur
# récupération, sous un seul nom. Succès, « non trouvé » et saturation s'éprouvent de bout en bout
# contre le FakeClient ; le contenu non servi et la panne, qu'il ne sait pas produire faute de
# stockage, par bouchon de classe.
RSpec.describe Portail::HubAPI::Attachments do
  let(:delivery_id) { "94b1b09d-b47f-4480-9b48-93b8b36108f2" }
  let(:attachment_id) { "b7e3c2a0-5d1f-4c8e-9a6b-3f2e1d0c9b8a" }
  # Ce que la trace porte, invariable d'un exemple à l'autre : seuls les exemples qui l'éprouvent
  # citent ces valeurs.
  let(:trace) do
    {filename: "certificat.pdf", author: "Alice Martin", siret: "12345678901234", insee_code: "75056"}
  end

  def events_path = "#{HubApiV1::Case::PATH}/#{delivery_id}/events"

  def causes_of(error) = error.cause ? [error.cause.class, *causes_of(error.cause)] : []

  # Les octets que le fake et les bouchons servent par défaut pour cette pièce, de la taille que
  # la factory annonce.
  def served_body(id = attachment_id) = attachment_body_for(build_v2_attachment(id: id))

  # Un dossier que le fake sert vraiment, avec les pièces demandées dedans — et servi à
  # l'organisation qui trace : le verbe d'écriture rejoue cette borne avant d'écrire.
  def add_served_case(client, attachment_ids = [attachment_id])
    client.add_case(build_v2_delivery(id: delivery_id,
      recipient: build_v2_recipient(siret: trace[:siret], code_insee: trace[:insee_code]),
      data_package: build_v2_data_package(attachments: attachment_ids.map { |id| build_v2_attachment(id: id) })))
  end

  # Aucune exception de la gem ne doit survivre à cette couche. Seule la panne est signalée : un
  # robot qui balaie des adresses ne doit pas noyer la supervision.
  content_errors = {
    "an attachment the upstream does not serve" => {
      raised: HubApiV1::V2::AttachmentNotFoundError, translated: Portail::HubAPI::NotFound, reported: false
    },
    "an identifier the upstream refuses" => {
      raised: HubApiV1::V2::InvalidArgumentError, translated: Portail::HubAPI::InvalidRequest, reported: false
    },
    "a content the upstream could not serve" => {
      raised: HubApiV1::V2::AttachmentUnavailableError, translated: Portail::HubAPI::ContentUnavailable,
      reported: false
    },
    # Le compte du portail n'est pas autorisé sur la route : un incident d'exploitation, pas une
    # situation à expliquer à l'agent.
    "a configuration refusal" => {
      raised: HubApiV1::Client::ForbiddenError, translated: Portail::HubAPI::Unavailable, reported: true
    },
    "a transport failure" => {
      raised: HubApiV1::Client::Error, translated: Portail::HubAPI::Unavailable, reported: true
    },
    "an upstream error of any other family" => {
      raised: HubApiV1::Error, translated: Portail::HubAPI::Unavailable, reported: true
    }
  }

  # Une pièce reçue autrement qu'entière : ni remise ni tracée, mais signalée, à la différence d'un
  # contenu non servi. Le fake sert 1024 octets ; `byte_size` est ce que l'inventaire annonce.
  # Le fake coupe sans erreur réseau : la chaîne s'arrête à l'erreur du client de la gem, là où la
  # production porte encore Net::ReadTimeout, Errno::ECONNRESET…
  cut = {
    reason: :transfer_interrupted,
    chain: [HubApiV1::V2::AttachmentTransferInterruptedError, HubApiV1::Client::TransferInterruptedError],
    cause: "HubApiV1::Client::TransferInterruptedError"
  }
  incomplete_pieces = {
    "a transfer cut before the first block" => {cut_after: 0, received: 0, **cut},
    "a transfer cut in the middle" => {cut_after: 512, received: 512, **cut},
    "a transfer cut just before the end" => {cut_after: 1023, received: 1023, **cut},
    "a size other than the announced one" => {byte_size: 1000, reason: :size_mismatch, received: 1024, chain: []},
    "a size the inventory does not give" => {byte_size: nil, reason: :size_mismatch, received: 1024, chain: []},
    "a negative size" => {byte_size: -1, reason: :size_mismatch, received: 1024, chain: []}
  }

  # L'écriture a son propre rescue, et ses propres refus : ce qui survient APRÈS les octets se
  # traduit comme ce qui survient avant, sans quoi une panne de la trace passerait pour un fichier
  # absent.
  trace_errors = {
    "a delivery whose history is full" => {
      raised: HubApiV1::V2::DeliveryEventLimitReachedError,
      translated: Portail::HubAPI::EventLimitReached, reported: false
    },
    # La garde de périmètre que le verbe rejoue avant d'écrire : le dossier a disparu, ou n'a
    # jamais été celui de cette organisation.
    "a delivery the upstream refuses to serve" => {
      raised: HubApiV1::V2::DeliveryNotFoundError, translated: Portail::HubAPI::NotFound, reported: false
    },
    "a trace the upstream refuses before any call" => {
      raised: HubApiV1::V2::InvalidArgumentError, translated: Portail::HubAPI::InvalidRequest, reported: false
    },
    "a transport failure on the write" => {
      raised: HubApiV1::Client::Error, translated: Portail::HubAPI::Unavailable, reported: true
    }
  }

  describe ".download" do
    let(:attachment) { build(:portail_attachment, id: attachment_id) }
    let(:delivery) { build(:portail_delivery, id: delivery_id, attachments: [attachment]) }

    # Des octets qui ne sont pas de l'UTF-8 valide : un ré-encodage en route se verrait. Sans nom,
    # le fichier ne peut être rouvert par personne : il se lit par son descripteur.
    it "returns the bytes of the attachment untouched, in an unnamed file, rewound" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      body = "%PDF-1.7\n\xFF\xFE\x00binaire".b
      client.add_attachment_content(attachment_id: attachment_id, body: body)
      piece = build(:portail_attachment, id: attachment_id, byte_size: body.bytesize)

      file = described_class.download(delivery: delivery, attachment: piece, **trace, client: client)

      expect(file.path).to be_nil
      expect(file.pos).to eq(0)
      expect(file.read).to eq(body)
    ensure
      file&.close!
    end

    # La pièce n'est jamais entière en mémoire : chaque bloc part sur le disque dès son arrivée.
    it "writes each block to the file as it arrives" do
      client = HubApiV1::Testing::FakeClient.new(download_chunk_size: 400)
      add_served_case(client)
      written = []
      expect(Tempfile).to receive(:new).and_wrap_original do |new, *args, **options|
        new.call(*args, **options).tap do |file|
          expect(file).to receive(:write).exactly(3).times.and_wrap_original { |write, block| written << write.call(block) }
        end
      end

      described_class.download(delivery: delivery, attachment: attachment, **trace, client: client).close!

      expect(written).to eq([400, 400, 224])
    end

    # L'invariant du chantier : les octets reviennent ET l'historique du dossier a gagné la trace.
    # Il s'éprouve contre le fake, pas par bouchon — c'est l'écriture réelle qui compte.
    it "records the retrieval in the history of the delivery" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)

      described_class.download(delivery: delivery, attachment: attachment, **trace, client: client).close!

      history = HubApiV1::V2::Delivery.find(id: delivery_id, siret: trace[:siret],
        code_insee: trace[:insee_code], client: client).events
      expect(history.last).to have_attributes(event_type: :"attachment.downloaded",
        content: "certificat.pdf", author: "Alice Martin")
    end

    # Hash complet : un paramètre inattendu doit se voir.
    it "sends the portal vocabulary as the upstream keywords" do
      client = HubApiV1::Testing::FakeClient.new
      expect(HubApiV1::V2::Attachment).to receive(:download).with(
        delivery_id: delivery_id, id: attachment_id, client: client
      ).and_yield(served_body)
      # `notify: false` est une décision, pas un défaut hérité : elle se lit au site d'appel.
      expect(HubApiV1::V2::Delivery).to receive(:record_attachment_download).with(
        id: delivery_id, filename: "certificat.pdf", author: "Alice Martin",
        siret: "12345678901234", code_insee: "75056", notify: false, client: client
      ).and_return(build_v2_event)

      described_class.download(delivery: delivery, attachment: attachment, **trace, client: client).close!
    end

    it "hands the gem its shared client when none is injected" do
      shared = use_hub_api_fake_client
      expect(HubApiV1::V2::Attachment).to receive(:download).with(
        delivery_id: delivery_id, id: attachment_id, client: shared
      ).and_yield(served_body)
      # `hash_including` : le hash complet est éprouvé par l'exemple précédent ; celui-ci ne porte
      # que sur le client servi par défaut.
      expect(HubApiV1::V2::Delivery).to receive(:record_attachment_download)
        .with(hash_including(client: shared)).and_return(build_v2_event)

      described_class.download(delivery: delivery, attachment: attachment, **trace).close!
    end

    # « Pas de trace, pas de fichier » : l'écriture refusée, l'appelant n'obtient rien. Le dossier
    # plein est un état durable de l'amont, pas un incident — rien ne part vers la supervision.
    it "serves nothing and closes the file when the history of the delivery is full" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      client.saturate_case(delivery_id)
      files = watch_tempfiles
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      }.to raise_error(Portail::HubAPI::EventLimitReached)
      expect(files).to contain_exactly(be_released)
    end

    # hub-api refuse tout événement à un télédossier qui en compte 57 : le portail le sait sans lire
    # la pièce. Les événements comptés sont ceux que le détail affiche.
    it "refuses a delivery whose history holds 57 events before any upstream call or file" do
      client = HubApiV1::Testing::FakeClient.new
      full = build(:portail_delivery, id: delivery_id, attachments: [attachment],
        events: build_list(:portail_event, 57))
      expect(Tempfile).not_to receive(:new)
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.download(delivery: full, attachment: attachment, **trace, client: client)
      }.to raise_error(Portail::HubAPI::EventLimitReached)
      expect(client.requests).to be_empty
    end

    # En deçà, la trace reste l'arbitre : un SI déposant peut écrire entre la lecture et le clic.
    it "reads and traces a piece of a delivery whose history holds 56 events" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      nearly_full = build(:portail_delivery, id: delivery_id, attachments: [attachment],
        events: build_list(:portail_event, 56))

      described_class.download(delivery: nearly_full, attachment: attachment, **trace, client: client).close!

      expect(client.requests_to(events_path)).not_to be_empty
    end

    # L'ordre est le contrat : sans octets, rien à tracer — une pièce que l'amont ne sert pas ne
    # doit pas consommer un des emplacements d'événements du dossier.
    it "writes no trace and closes the file when the content itself could not be served" do
      use_hub_api_fake_client
      stub_hub_api_v2_attachment_unavailable(attachment_id)
      files = watch_tempfiles
      expect(HubApiV1::V2::Delivery).not_to receive(:record_attachment_download)

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace)
      }.to raise_error(Portail::HubAPI::ContentUnavailable)
      expect(files).to contain_exactly(be_released)
    end

    # Un fichier vide attend 0 octet : il est entier.
    it "returns an empty file, traced, for a piece announced and received empty" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      client.add_attachment_content(attachment_id: attachment_id, body: "")
      empty = build(:portail_attachment, id: attachment_id, byte_size: 0)

      file = described_class.download(delivery: delivery, attachment: empty, **trace, client: client)

      expect(file.read).to eq("")
      expect(client.requests_to(events_path)).not_to be_empty
    ensure
      file&.close!
    end

    incomplete_pieces.each do |situation, piece|
      it "raises IncompleteContent for #{situation}, reported and logged, untraced, the file closed" do
        client = HubApiV1::Testing::FakeClient.new(download_chunk_size: 256)
        add_served_case(client)
        client.interrupt_next_download(after_bytes: piece[:cut_after]) if piece[:cut_after]
        announced = build(:portail_attachment, id: attachment_id, byte_size: piece.fetch(:byte_size, 1024))
        files = watch_tempfiles
        # Les identifiants techniques, les tailles et la classe d'origine d'une coupure : ni l'agent,
        # ni le nom de la pièce, ni message d'erreur.
        details = {delivery_id: delivery_id, attachment_id: attachment_id, reason: piece[:reason],
                   expected_size: announced.byte_size, received_size: piece[:received], **piece.slice(:cause)}
        # Lue au signalement : le `raise` qui suit attacherait sinon la cause au même objet.
        reported_chain = nil
        expect(Rails.error).to receive(:report)
          .with(an_instance_of(Portail::HubAPI::IncompleteContent), handled: true, context: details) do
            reported_chain = causes_of(it)
          end

        events = capture_semantic_logger_events do
          expect {
            described_class.download(delivery: delivery, attachment: announced, **trace, client: client)
          }.to raise_error(Portail::HubAPI::IncompleteContent, piece[:reason].to_s)
        end

        expect(reported_chain).to eq(piece[:chain])
        expect(events).to contain_exactly(be_a_semantic_logger_event(
          level: :warn, message: "Pièce reçue incomplète", payload: details
        ))
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end
    end

    it "names the network error at the end of the chain as the cause of a cut, logged and reported" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      expect(client).to receive(:get_binary) do |*, &on_chunk|
        on_chunk.call(served_body.byteslice(0, 512))
        raise HubApiV1::Client::TransferInterruptedError, "Transfer interrupted", cause: Net::ReadTimeout.new
      end
      details = {delivery_id: delivery_id, attachment_id: attachment_id, reason: :transfer_interrupted,
                 expected_size: 1024, received_size: 512, cause: "Net::ReadTimeout"}
      expect(Rails.error).to receive(:report)
        .with(an_instance_of(Portail::HubAPI::IncompleteContent), handled: true, context: details)

      events = capture_semantic_logger_events do
        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
        }.to raise_error(Portail::HubAPI::IncompleteContent) { |error|
          expect(causes_of(error)).to eq([HubApiV1::V2::AttachmentTransferInterruptedError,
            HubApiV1::Client::TransferInterruptedError, Net::ReadTimeout])
        }
      end

      expect(events).to contain_exactly(be_a_semantic_logger_event(
        level: :warn, message: "Pièce reçue incomplète", payload: details
      ))
    end

    it "lets a full disk at the creation of the file through, before any call" do
      client = HubApiV1::Testing::FakeClient.new
      expect(Tempfile).to receive(:new).and_raise(Errno::ENOSPC)

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      }.to raise_error(Errno::ENOSPC)
      expect(client.requests).to be_empty
    end

    # Une erreur qui n'est pas de la gem (disque plein…) remonte telle quelle, sans trace. Le
    # dernier bloc peut attendre dans le tampon de Ruby : le disque plein ne se révèle qu'au vidage.
    {"writing" => :write, "flushing" => :rewind}.each do |step, method|
      it "closes the file and writes no trace when #{step} the file fails" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client)
        files = []
        expect(Tempfile).to receive(:new).and_wrap_original do |new, *args, **options|
          new.call(*args, **options).tap do |file|
            expect(file).to receive(method).and_raise(Errno::ENOSPC)
            files << file
          end
        end

        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
        }.to raise_error(Errno::ENOSPC)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end
    end

    # Rien n'est bouchonné : c'est le vrai « non trouvé » de l'amont qui doit se produire. Le
    # journal, au message stable, porte ce qui situe la pièce et rien d'autre.
    it "lets an attachment the delivery does not carry reach the upstream refusal, logged, unreported" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      missing_id = "c9d8e7f6-1a2b-4c3d-8e4f-5a6b7c8d9e0f"
      expect(Rails.logger).to receive(:warn).with("Pièce introuvable chez l'amont",
        delivery_id: delivery_id, attachment_id: missing_id)
      expect(Rails.error).not_to receive(:report)

      expect {
        described_class.download(delivery: delivery, attachment: build(:portail_attachment, id: missing_id),
          **trace, client: client)
      }.to raise_error(Portail::HubAPI::NotFound)
    end

    it "lets an identifier that is not a UUID reach the upstream refusal before any call" do
      client = HubApiV1::Testing::FakeClient.new

      expect {
        described_class.download(delivery: delivery, attachment: build(:portail_attachment, id: ".."),
          **trace, client: client)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
      expect(client.requests).to be_empty
    end

    # Le seul signal d'une panne de la route de contenu, que l'amont confond avec une pièce
    # purgée : une ligne au message stable, comptable en agrégat, sans rapport d'erreur.
    it "logs an unserved content with what locates it, unreported" do
      use_hub_api_fake_client
      stub_hub_api_v2_attachment_unavailable(attachment_id)
      expect(Rails.logger).to receive(:warn).with("Contenu de pièce non servi par l'amont",
        delivery_id: delivery_id, attachment_id: attachment_id)

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace)
      }.to raise_error(Portail::HubAPI::ContentUnavailable)
    end

    content_errors.each do |situation, error|
      it "raises #{error[:translated].name.demodulize} for #{situation}, reported: #{error[:reported]}" do
        use_hub_api_fake_client
        expect(HubApiV1::V2::Attachment).to receive(:download).and_raise(error[:raised])
        if error[:reported]
          expect(Rails.error).to receive(:report).with(instance_of(error[:raised]), handled: true)
        else
          expect(Rails.error).not_to receive(:report)
        end

        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace)
        }.to raise_error(error[:translated])
      end
    end

    trace_errors.each do |situation, error|
      it "raises #{error[:translated].name.demodulize} for #{situation}, reported: #{error[:reported]}" do
        use_hub_api_fake_client
        expect(HubApiV1::V2::Attachment).to receive(:download).and_yield(served_body)
        expect(HubApiV1::V2::Delivery).to receive(:record_attachment_download).and_raise(error[:raised])
        if error[:reported]
          expect(Rails.error).to receive(:report).with(instance_of(error[:raised]), handled: true)
        else
          expect(Rails.error).not_to receive(:report)
        end

        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace)
        }.to raise_error(error[:translated])
      end
    end
  end

  describe ".download, for an attachment added by an event" do
    let(:event_id) { "e2222222-2222-2222-2222-222222222222" }
    let(:attachment) { build(:portail_attachment, id: attachment_id) }
    let(:delivery) do
      build(:portail_delivery, id: delivery_id, attachments: [],
        events: [build(:portail_event, id: event_id, attachments: [attachment])])
    end

    # La pièce sur un événement du dossier, aucune au dépôt : seule la route de l'événement la sert.
    def add_case_with_event_piece(client)
      client.add_case(build_v2_delivery(id: delivery_id,
        recipient: build_v2_recipient(siret: trace[:siret], code_insee: trace[:insee_code]),
        data_package: build_v2_data_package(attachments: []),
        events: [build_v2_event(id: event_id, event_type: :"attachment.created",
          attachments: [build_v2_attachment(id: attachment_id)])]))
    end

    it "returns the bytes of the event attachment untouched, in an unnamed file" do
      client = HubApiV1::Testing::FakeClient.new
      add_case_with_event_piece(client)
      body = "%PDF-1.7\n\xFF\xFE\x00binaire".b
      client.add_attachment_content(attachment_id: attachment_id, body: body)
      piece = build(:portail_attachment, id: attachment_id, byte_size: body.bytesize)

      file = described_class.download(delivery: delivery, attachment: piece, **trace, client: client)

      expect(file.path).to be_nil
      expect(file.read).to eq(body)
    ensure
      file&.close!
    end

    # La trace d'une pièce du dépôt, telle quelle : la lecture V1 apparie l'une et l'autre par le
    # nom brut.
    it "records the retrieval in the history of the delivery under the raw filename" do
      client = HubApiV1::Testing::FakeClient.new
      add_case_with_event_piece(client)

      described_class.download(delivery: delivery, attachment: attachment,
        **trace, filename: "Décision n°1 (signée).pdf", client: client).close!

      history = HubApiV1::V2::Delivery.find(id: delivery_id, siret: trace[:siret],
        code_insee: trace[:insee_code], client: client).events
      expect(history.last).to have_attributes(event_type: :"attachment.downloaded",
        content: "Décision n°1 (signée).pdf", author: "Alice Martin")
    end

    # Hash complet : un paramètre inattendu doit se voir.
    it "sends the three identifiers to the upstream, then the same trace as a deposit piece" do
      client = HubApiV1::Testing::FakeClient.new
      expect(HubApiV1::V2::Attachment).to receive(:download_from_event).with(
        delivery_id: delivery_id, event_id: event_id, id: attachment_id, client: client
      ).ordered.and_yield(served_body)
      expect(HubApiV1::V2::Delivery).to receive(:record_attachment_download).with(
        id: delivery_id, filename: "certificat.pdf", author: "Alice Martin",
        siret: "12345678901234", code_insee: "75056", notify: false, client: client
      ).ordered.and_return(build_v2_event)

      described_class.download(delivery: delivery, attachment: attachment, **trace, client: client).close!
    end

    # Par bouchons : saturer le dossier du fake en remplacerait l'historique, événement de la pièce
    # compris.
    it "serves nothing when the history of the delivery is full" do
      use_hub_api_fake_client
      stub_hub_api_v2_event_attachment_downloaded(delivery_id: delivery_id, event_id: event_id, id: attachment_id)
      stub_hub_api_v2_attachment_download_limit_reached(delivery_id)

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace)
      }.to raise_error(Portail::HubAPI::EventLimitReached)
    end

    it "writes no trace when the content itself could not be served" do
      use_hub_api_fake_client
      stub_hub_api_v2_event_attachment_unavailable(delivery_id: delivery_id, event_id: event_id, id: attachment_id)
      expect(HubApiV1::V2::Delivery).not_to receive(:record_attachment_download)
      expect(Rails.logger).to receive(:warn).with("Contenu de pièce non servi par l'amont",
        delivery_id: delivery_id, attachment_id: attachment_id)

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace)
      }.to raise_error(Portail::HubAPI::ContentUnavailable)
    end

    # La coupure se rattrape avant le contenu non servi, dont elle descend : sur cette route aussi.
    it "raises IncompleteContent, reported, untraced, for a transfer cut on the route of the event" do
      client = HubApiV1::Testing::FakeClient.new
      add_case_with_event_piece(client)
      client.interrupt_next_download(after_bytes: 512)
      expect(Rails.error).to receive(:report).with(an_instance_of(Portail::HubAPI::IncompleteContent),
        handled: true, context: {delivery_id: delivery_id, attachment_id: attachment_id, reason: :transfer_interrupted,
                                 expected_size: 1024, received_size: 512,
                                 cause: "HubApiV1::Client::TransferInterruptedError"})

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      }.to raise_error(Portail::HubAPI::IncompleteContent)
      expect(client.requests_to(events_path)).to be_empty
    end

    # Hash complet sur la route : parmi plusieurs événements, celui qui porte la pièce, et lui seul.
    it "asks the upstream for the event that carries the attachment among the others" do
      other = build(:portail_event, id: "e3333333-3333-3333-3333-333333333333",
        attachments: [build(:portail_attachment, id: "d4c3b2a1-6e5f-4a7b-8c9d-0e1f2a3b4c5d")])
      delivery = build(:portail_delivery, id: delivery_id, attachments: [],
        events: [other, build(:portail_event, id: event_id, attachments: [attachment])])
      client = HubApiV1::Testing::FakeClient.new
      expect(HubApiV1::V2::Attachment).to receive(:download_from_event).with(
        delivery_id: delivery_id, event_id: event_id, id: attachment_id, client: client
      ).and_yield(served_body)
      expect(HubApiV1::V2::Delivery).to receive(:record_attachment_download).and_return(build_v2_event)

      described_class.download(delivery: delivery, attachment: attachment, **trace, client: client).close!
    end

    it "refuses an event identifier that is not a UUID before any upstream call" do
      delivery = build(:portail_delivery, id: delivery_id, attachments: [],
        events: [build(:portail_event, id: "../attachments", attachments: [attachment])])
      client = HubApiV1::Testing::FakeClient.new

      expect {
        described_class.download(delivery: delivery, attachment: attachment, **trace, client: client)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
      expect(client.requests).to be_empty
    end

    content_errors.each do |situation, error|
      it "raises #{error[:translated].name.demodulize} for #{situation}, reported: #{error[:reported]}" do
        use_hub_api_fake_client
        expect(HubApiV1::V2::Attachment).to receive(:download_from_event).and_raise(error[:raised])
        if error[:reported]
          expect(Rails.error).to receive(:report).with(instance_of(error[:raised]), handled: true)
        else
          expect(Rails.error).not_to receive(:report)
        end

        expect {
          described_class.download(delivery: delivery, attachment: attachment, **trace)
        }.to raise_error(error[:translated])
      end
    end
  end

  describe ".download_all" do
    let(:archive_trace) { trace.except(:filename).merge(archive_filename: "20260923-14.05_DOSSIER-42.zip") }

    def content_path(id) = "#{HubApiV1::Case::PATH}/#{delivery_id}/attachments/#{id}"

    def content_requests(client) = client.requests.count { |request| request.verb == :get_binary }

    def recorded_events(client)
      HubApiV1::V2::Delivery.find(id: delivery_id, siret: trace[:siret], code_insee: trace[:insee_code],
        client: client).events
    end

    # Sans nom, l'archive se relit par son descripteur.
    def entries_of(archive)
      Zip::File.open_buffer(StringIO.new(archive.read)).entries
        .map { |entry| {name: entry.name, body: entry.get_input_stream.read} }
    end

    def intercept_archive(&on_archive)
      expect(Portail::Archive).to receive(:new).and_wrap_original { |new, *args| new.call(*args).tap(&on_archive) }
    end

    # La taille du fichier temporaire au moment de sa fermeture.
    def watch_size_at_closing
      sizes = []
      expect(Tempfile).to receive(:new).and_wrap_original do |new, *args, **options|
        new.call(*args, **options).tap { |file| record_size_at_closing(file, sizes) }
      end
      sizes
    end

    def record_size_at_closing(file, sizes)
      expect(file).to receive(:close!).and_wrap_original do |close|
        sizes << file.size
        close.call
      end
    end

    context "with two received attachments" do
      let(:delivery) do
        build(:portail_delivery, id: delivery_id, attachments: [
          build(:portail_attachment, id: attachment_id, filename: "certificat.pdf"),
          build(:portail_attachment, id: "d4c3b2a1-6e5f-4a7b-8c9d-0e1f2a3b4c5d", filename: "annexe.xml")
        ])
      end

      # L'invariant du chantier, contre le fake : les lectures dans l'ordre, puis une seule écriture,
      # et seulement après la dernière.
      it "records a single trace of all attachments, after the last content only" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))

        described_class.download_all(delivery: delivery, **archive_trace, client: client).close!

        watched = delivery.attachments.map { |attachment| content_path(attachment.id) } + [events_path]
        expect(client.requests.map(&:path).select { |path| watched.include?(path) }).to eq(watched)
        expect(recorded_events(client).last).to have_attributes(event_type: :"attachment.all_downloaded",
          content: "20260923-14.05_DOSSIER-42.zip", author: "Alice Martin", metadata: {})
      end

      # Aucune pièce n'est jamais entière en mémoire : chaque bloc entre dans le zip dès son
      # arrivée, la pièce suivante n'est lue qu'une fois la précédente écrite.
      it "writes each block to the archive as it arrives, one piece after the other" do
        client = HubApiV1::Testing::FakeClient.new(download_chunk_size: 400)
        add_served_case(client, delivery.attachments.map(&:id))
        writes = []
        expect(Zip::OutputStream).to receive(:new).and_wrap_original do |new, *args, **options|
          new.call(*args, **options).tap do |zip|
            expect(zip).to receive(:<<).exactly(6).times.and_wrap_original do |write, block|
              writes << [content_requests(client), block.bytesize]
              write.call(block)
            end
          end
        end

        described_class.download_all(delivery: delivery, **archive_trace, client: client).close!

        expect(writes).to eq([[1, 400], [1, 400], [1, 224], [2, 400], [2, 400], [2, 224]])
      end

      # Une archive sans nom : rien ne reste après un arrêt brutal, et rien ne la rouvre par son
      # chemin.
      it "writes the archive into an unnamed file" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))

        archive = described_class.download_all(delivery: delivery, **archive_trace, client: client)

        expect(archive.path).to be_nil
        expect(entries_of(archive).size).to eq(2)
      ensure
        archive&.close!
      end

      # Hash complet : un paramètre inattendu doit se voir. L'auteur part tel quel.
      it "sends the portal vocabulary as the upstream keywords" do
        client = HubApiV1::Testing::FakeClient.new
        delivery.attachments.each do |attachment|
          expect(HubApiV1::V2::Attachment).to receive(:download)
            .with(delivery_id: delivery_id, id: attachment.id, client: client).ordered.and_yield(served_body(attachment.id))
        end
        # `notify: false` est une décision, pas un défaut hérité : elle se lit au site d'appel.
        expect(HubApiV1::V2::Delivery).to receive(:record_all_attachments_download).with(
          id: delivery_id, filename: "20260923-14.05_DOSSIER-42.zip", author: "Alice Martin",
          siret: "12345678901234", code_insee: "75056", notify: false, client: client
        ).ordered.and_return(build_v2_event)

        described_class.download_all(delivery: delivery, **archive_trace, client: client).close!
      end

      it "hands the gem its shared client when none is injected" do
        shared = use_hub_api_fake_client
        delivery.attachments.each do |attachment|
          expect(HubApiV1::V2::Attachment).to receive(:download)
            .with(delivery_id: delivery_id, id: attachment.id, client: shared).ordered.and_yield(served_body(attachment.id))
        end
        # `hash_including` : le hash complet est éprouvé par l'exemple précédent ; celui-ci ne porte
        # que sur le client servi par défaut.
        expect(HubApiV1::V2::Delivery).to receive(:record_all_attachments_download)
          .with(hash_including(client: shared)).ordered.and_return(build_v2_event)

        described_class.download_all(delivery: delivery, **archive_trace).close!
      end

      # Pas d'archive partielle : la pièce déjà écrite disparaît avec le fichier.
      it "stops at a content the upstream does not serve, untraced, and closes the archive" do
        client = use_hub_api_fake_client
        add_served_case(client, delivery.attachments.map(&:id))
        stub_hub_api_v2_attachment_downloaded(attachment_id)
        stub_hub_api_v2_attachment_unavailable(delivery.attachments.last.id)
        files = watch_tempfiles

        expect {
          described_class.download_all(delivery: delivery, **archive_trace)
        }.to raise_error(Portail::HubAPI::ContentUnavailable)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      it "stops at a content the upstream fails to read, reported, untraced, and closes the archive" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        files = watch_tempfiles
        expect(HubApiV1::V2::Attachment).to receive(:download).and_raise(HubApiV1::Client::Error)
        expect(Rails.error).to receive(:report).with(instance_of(HubApiV1::Client::Error), handled: true)

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Portail::HubAPI::Unavailable)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      # La première pièce est déjà dans le zip : c'est l'archive entière qui est abandonnée.
      # Le bouchon lève l'erreur V2 sans cause : elle est sa propre origine.
      it "abandons the archive, untraced, when the second piece is cut" do
        client = use_hub_api_fake_client
        add_served_case(client, delivery.attachments.map(&:id))
        stub_hub_api_v2_attachment_downloaded(attachment_id)
        stub_hub_api_v2_attachment_transfer_interrupted(delivery.attachments.last.id)
        files = watch_tempfiles
        expect(Rails.error).to receive(:report).with(an_instance_of(Portail::HubAPI::IncompleteContent),
          handled: true, context: {delivery_id: delivery_id, attachment_id: delivery.attachments.last.id,
                                   reason: :transfer_interrupted, expected_size: 1024, received_size: 512,
                                   cause: "HubApiV1::V2::AttachmentTransferInterruptedError"})

        expect {
          described_class.download_all(delivery: delivery, **archive_trace)
        }.to raise_error(Portail::HubAPI::IncompleteContent, "transfer_interrupted")
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      it "abandons the archive, untraced, when the second piece differs from its announced size" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        client.add_attachment_content(attachment_id: delivery.attachments.last.id, body: "court".b)
        files = watch_tempfiles
        expect(Rails.error).to receive(:report).with(an_instance_of(Portail::HubAPI::IncompleteContent),
          handled: true, context: {delivery_id: delivery_id, attachment_id: delivery.attachments.last.id,
                                   reason: :size_mismatch, expected_size: 1024, received_size: 5})

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Portail::HubAPI::IncompleteContent, "size_mismatch")
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      # La copie du descripteur tenue par rubyzip garderait sinon l'espace disque jusqu'au GC.
      it "empties the archive before closing it when the writing stops" do
        use_hub_api_fake_client
        stub_hub_api_v2_attachment_downloaded(attachment_id)
        stub_hub_api_v2_attachment_unavailable(delivery.attachments.last.id)
        sizes = watch_size_at_closing

        expect {
          described_class.download_all(delivery: delivery, **archive_trace)
        }.to raise_error(Portail::HubAPI::ContentUnavailable)
        expect(sizes).to eq([0])
      end

      # Rien n'est bouchonné : c'est le vrai « non trouvé » de l'amont qui doit se produire.
      it "lets an attachment the delivery does not carry reach the upstream refusal, untraced" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, [attachment_id])
        files = watch_tempfiles
        expect(Rails.error).not_to receive(:report)

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Portail::HubAPI::NotFound)
        expect(client.requests_to(content_path(delivery.attachments.last.id))).not_to be_empty
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      # Un état durable de l'amont, pas un incident : rien ne part vers la supervision. Le fake
      # journalise le POST avant de le refuser : c'est l'historique relu qui prouve l'absence de trace.
      it "refuses a delivery whose history is full, unreported, untraced and without archive" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        client.saturate_case(delivery_id)
        full = recorded_events(client).size
        files = watch_tempfiles
        expect(Rails.error).not_to receive(:report)

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Portail::HubAPI::EventLimitReached)
        expect(recorded_events(client).size).to eq(full)
        expect(files).to contain_exactly(be_released)
      end

      # L'écriture refuse un dossier hors du périmètre de l'organisation, avant tout POST.
      it "refuses a delivery outside the perimeter at the write, unreported, untraced and without archive" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        files = watch_tempfiles
        expect(Rails.error).not_to receive(:report)

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, siret: "98765432109876",
            client: client)
        }.to raise_error(Portail::HubAPI::NotFound)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      # Une erreur qui n'est pas de la gem (disque plein…) remonte telle quelle, sans trace.
      it "closes the archive and writes no trace when writing the archive fails" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        files = watch_tempfiles
        intercept_archive { |archive| expect(archive).to receive(:add).and_raise(Errno::ENOSPC) }

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Errno::ENOSPC)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      it "lets a full disk at the creation of the archive through, before any call" do
        client = HubApiV1::Testing::FakeClient.new
        expect(Tempfile).to receive(:new).and_raise(Errno::ENOSPC)

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Errno::ENOSPC)
        expect(client.requests).to be_empty
      end

      # Le répertoire central s'écrit à la fermeture : un zip qui n'a pas pu se fermer n'est pas remis,
      # donc pas tracé.
      it "closes the archive and writes no trace when closing the archive fails" do
        client = HubApiV1::Testing::FakeClient.new
        add_served_case(client, delivery.attachments.map(&:id))
        files = watch_tempfiles
        expect(Zip::OutputStream).to receive(:new).and_wrap_original do |new, *args, **options|
          new.call(*args, **options).tap { |zip| expect(zip).to receive(:close_buffer).and_raise(Errno::ENOSPC) }
        end

        expect {
          described_class.download_all(delivery: delivery, **archive_trace, client: client)
        }.to raise_error(Errno::ENOSPC)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end

      trace_errors.each do |situation, error|
        it "raises #{error[:translated].name.demodulize} for #{situation}, reported: #{error[:reported]}" do
          use_hub_api_fake_client
          files = watch_tempfiles
          expect(HubApiV1::V2::Attachment).to receive(:download).twice.and_yield(served_body)
          expect(HubApiV1::V2::Delivery).to receive(:record_all_attachments_download).and_raise(error[:raised])
          if error[:reported]
            expect(Rails.error).to receive(:report).with(instance_of(error[:raised]), handled: true)
          else
            expect(Rails.error).not_to receive(:report)
          end

          expect {
            described_class.download_all(delivery: delivery, **archive_trace)
          }.to raise_error(error[:translated])
          expect(files).to contain_exactly(be_released)
        end
      end
    end

    # Le nommage des entrées appartient à Portail::Archive : ici, l'ordre et le tri des pièces.
    it "returns the zip of the received attachments only, in their order, rewound" do
      client = HubApiV1::Testing::FakeClient.new
      received_id = "d4c3b2a1-6e5f-4a7b-8c9d-0e1f2a3b4c5d"
      pending_id = "b0000000-0000-0000-0000-000000000000"
      add_served_case(client, [attachment_id, pending_id, received_id])
      client.add_attachment_content(attachment_id: attachment_id, body: "%PDF-1.7\n\xFF\xFE\x00premier".b)
      client.add_attachment_content(attachment_id: received_id, body: "<annexe/>".b)
      delivery = build(:portail_delivery, id: delivery_id, attachments: [
        build(:portail_attachment, id: attachment_id, filename: "certificat.pdf", byte_size: 19),
        build(:portail_attachment, id: pending_id, state: "pending"),
        build(:portail_attachment, id: received_id, filename: "annexe.xml", byte_size: 9)
      ])

      archive = described_class.download_all(delivery: delivery, **archive_trace, client: client)

      expect(archive).to be_a(Tempfile)
      expect(archive).to be_binmode
      expect(archive.pos).to eq(0)
      expect(entries_of(archive)).to eq([
        {name: "20260923-14.05_DOSSIER-42/certificat.pdf", body: "%PDF-1.7\n\xFF\xFE\x00premier".b},
        {name: "20260923-14.05_DOSSIER-42/annexe.xml", body: "<annexe/>".b}
      ])
      expect(client.requests_to(content_path(pending_id))).to be_empty
    ensure
      archive&.close!
    end

    # La liste s'arrête sur l'identifiant refusé : la pièce d'avant a été lue, rien n'est tracé.
    it "stops at an identifier that is not a UUID, untraced, and closes the archive" do
      client = HubApiV1::Testing::FakeClient.new
      add_served_case(client)
      delivery = build(:portail_delivery, id: delivery_id,
        attachments: [build(:portail_attachment, id: attachment_id), build(:portail_attachment, id: "..")])
      files = watch_tempfiles

      expect {
        described_class.download_all(delivery: delivery, **archive_trace, client: client)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
      expect(client.requests.map(&:path)).to eq([content_path(attachment_id)])
      expect(files).to contain_exactly(be_released)
    end

    # Une archive vide ne se trace pas : l'appelant répond introuvable avant d'en arriver là.
    it "refuses a delivery without any received attachment before any call" do
      client = HubApiV1::Testing::FakeClient.new
      delivery = build(:portail_delivery, id: delivery_id, attachments: [build(:portail_attachment, state: "rejected")])
      expect(Tempfile).not_to receive(:new)

      expect {
        described_class.download_all(delivery: delivery, **archive_trace, client: client)
      }.to raise_error(Portail::HubAPI::InvalidRequest)
      expect(client.requests).to be_empty
    end

    context "with pieces added by the history" do
      let(:event_id) { "e2222222-2222-2222-2222-222222222222" }
      let(:added_id) { "d4c3b2a1-6e5f-4a7b-8c9d-0e1f2a3b4c5d" }

      # Les mêmes pièces des deux côtés de la frontière : servies par le fake, lues par le portail.
      def serve(client, deposited: [], added: [])
        client.add_case(build_v2_delivery(id: delivery_id,
          recipient: build_v2_recipient(siret: trace[:siret], code_insee: trace[:insee_code]),
          data_package: build_v2_data_package(attachments: deposited.map { |piece| build_v2_attachment(piece) }),
          events: [build_v2_event(id: event_id, event_type: :"attachment.created",
            attachments: added.map { |piece| build_v2_attachment(piece) })]))
        build(:portail_delivery, id: delivery_id, attachments: deposited.map { |piece| portail_attachment(piece) },
          events: [build(:portail_event, id: event_id, attachments: added.map { |piece| portail_attachment(piece) })])
      end

      def portail_attachment(piece)
        build(:portail_attachment, **piece, state: piece.fetch(:state, :received).to_s)
      end

      it "returns the deposit pieces then the received added ones, each from its own route" do
        client = HubApiV1::Testing::FakeClient.new
        pending_id = "b0000000-0000-0000-0000-000000000000"
        delivery = serve(client, deposited: [{id: attachment_id, filename: "certificat.pdf", byte_size: 7}],
          added: [{id: added_id, filename: "complement.pdf", byte_size: 5},
            {id: pending_id, filename: "annexe.pdf", state: :pending}])
        client.add_attachment_content(attachment_id: attachment_id, body: "deposit".b)
        client.add_attachment_content(attachment_id: added_id, body: "added".b)

        archive = described_class.download_all(delivery: delivery, **archive_trace, client: client)

        expect(entries_of(archive)).to eq([
          {name: "20260923-14.05_DOSSIER-42/certificat.pdf", body: "deposit".b},
          {name: "20260923-14.05_DOSSIER-42/complement.pdf", body: "added".b}
        ])
        expect(client.requests_to(content_path(added_id))).to be_empty
        expect(client.requests.map(&:path)).to all(satisfy { |path| !path.end_with?(pending_id) })
      ensure
        archive&.close!
      end

      # Hash complet sur la route : seule celle de l'événement sert la pièce, puis une seule trace.
      it "archives a delivery whose only received piece was added, through the event that carries it" do
        client = HubApiV1::Testing::FakeClient.new
        delivery = build(:portail_delivery, id: delivery_id, attachments: [],
          events: [build(:portail_event, id: event_id, attachments: [build(:portail_attachment, id: added_id)])])
        expect(HubApiV1::V2::Attachment).not_to receive(:download)
        expect(HubApiV1::V2::Attachment).to receive(:download_from_event).with(
          delivery_id: delivery_id, event_id: event_id, id: added_id, client: client
        ).ordered.and_yield(served_body(added_id))
        expect(HubApiV1::V2::Delivery).to receive(:record_all_attachments_download).ordered.and_return(build_v2_event)

        described_class.download_all(delivery: delivery, **archive_trace, client: client).close!
      end

      # Le dépôt passe d'abord et garde son nom ; la pièce ajoutée homonyme prend le suffixe.
      it "keeps both pieces when an added one bears the name of a deposit piece" do
        client = HubApiV1::Testing::FakeClient.new
        delivery = serve(client, deposited: [{id: attachment_id, filename: "certificat.pdf", byte_size: 7}],
          added: [{id: added_id, filename: "Certificat.pdf", byte_size: 5}])
        client.add_attachment_content(attachment_id: attachment_id, body: "deposit".b)
        client.add_attachment_content(attachment_id: added_id, body: "added".b)

        archive = described_class.download_all(delivery: delivery, **archive_trace, client: client)

        expect(entries_of(archive)).to eq([
          {name: "20260923-14.05_DOSSIER-42/certificat.pdf", body: "deposit".b},
          {name: "20260923-14.05_DOSSIER-42/Certificat-1.pdf", body: "added".b}
        ])
      ensure
        archive&.close!
      end

      # Pas d'archive partielle, d'où que vienne la pièce manquante.
      it "stops at an added piece the upstream does not serve, untraced, and closes the archive" do
        client = use_hub_api_fake_client
        delivery = serve(client, deposited: [{id: attachment_id}], added: [{id: added_id}])
        stub_hub_api_v2_attachment_downloaded(attachment_id)
        stub_hub_api_v2_event_attachment_unavailable(delivery_id: delivery_id, event_id: event_id, id: added_id)
        files = watch_tempfiles

        expect {
          described_class.download_all(delivery: delivery, **archive_trace)
        }.to raise_error(Portail::HubAPI::ContentUnavailable)
        expect(client.requests_to(events_path)).to be_empty
        expect(files).to contain_exactly(be_released)
      end
    end
  end
end
