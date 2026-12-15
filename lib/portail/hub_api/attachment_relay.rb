# frozen_string_literal: true

module Portail
  module HubAPI
    # Remet une pièce à l'agent au fur et à mesure que l'amont la sert. Un fil lit l'amont dans un
    # fichier sans nom, à son rythme ; le corps de la réponse relit ce fichier au rythme de l'agent.
    # Tomcat coupe un lecteur qui cesse de lire 60 s : la lecture amont ne dépend jamais de l'agent.
    #
    # Le relais est le corps de la réponse ; sa fermeture arrête le fil, ferme le fichier et écrit
    # la ligne de suivi du téléchargement.
    class AttachmentRelay
      CHUNK_SIZE = 64.kilobytes

      # Une IOError : Puma la prend pour une connexion perdue et coupe sans rien écrire. Toute autre
      # exception lui ferait écrire une réponse 500 au milieu du corps, dont les octets pourraient
      # compléter le Content-Length.
      class Interrupted < IOError; end

      LEVELS = {delivered: :info, agent_gone: :info, refused: :info, upstream_cut: :warn, failed: :error}.freeze
      private_constant :LEVELS

      attr_reader :size

      # Ni le fil ni le corps ne courent sous les tags de la requête : ils sont recopiés ici.
      def initialize(size:, delivery_id:, attachment_id:, agent_id:)
        @size = size
        @identifiers = {delivery_id:, attachment_id:, agent_id:}
        @tags = SemanticLogger.named_tags
        @started_at = now
        @lock = Mutex.new
        @progress = ConditionVariable.new
        @state = :idle
        @received = 0
        @sent = 0
      end

      # Le bloc lit l'amont et passe chaque bloc à `write`, hors du contexte de la requête : ni
      # ActiveRecord, ni Current. Ses erreurs ne se perdent pas, `wait_first_block` ou le corps
      # les relèvent.
      def start(&read)
        @state = :waiting
        @file = Tempfile.new("piece", binmode: true).tap(&:unlink)
        @file.sync = true
        @reader = Thread.new { read_upstream(&read) }.tap { it.name = "attachment-relay" }
        self
      end

      def write(chunk)
        return if chunk.empty?

        @file.write(chunk)
        @lock.synchronize do
          @received += chunk.bytesize
          @state = :streaming if @state == :waiting
          @progress.broadcast
        end
      end

      # Au premier bloc, ou à la fin d'une pièce vide. Un échec de l'amont remonte tel quel : rien
      # n'est encore parti, l'appelant peut rendre une page.
      def wait_first_block
        @lock.synchronize do
          @progress.wait(@lock) while @state == :waiting
          raise @error if @state == :failed
        end
        @first_block_ms = elapsed_ms
        self
      end

      def each
        while @sent < @size
          chunk = next_chunk
          begin
            yield chunk
          rescue
            @outcome = :agent_gone
            raise
          end
          @sent += chunk.bytesize
        end
        @outcome = :delivered
      end

      # Rien n'est parti : la page d'erreur répond à l'agent.
      def refuse(error)
        @outcome, @reason, @stage = :refused, reason_for(error), refused_stage
        close
      end

      # Idempotent : appelé par Rack::TempfileReaper, qui ferme aussi le relais d'une réponse
      # jamais envoyée. Ne lève pas : chez Puma, l'exception remplacerait la connexion perdue.
      def close
        return if @closed

        @closed = true
        begin
          stop_reading
        ensure
          @file&.close!
          log_outcome
        end
      end
      alias_method :close!, :close

      private

      # Les signalements partis du fil n'ont pas le contexte de la requête : son identifiant le remplace.
      def read_upstream(&read)
        Rails.error.set_context(**report_context)
        SemanticLogger.named_tagged(@tags, &read)
        settle(:complete)
      rescue => error
        settle(:failed, error)
      ensure
        settle(:failed, Interrupted.new("upstream reader stopped"))
      end

      def settle(state, error = nil)
        @lock.synchronize do
          next unless reading?

          @state, @error = state, error
          @progress.broadcast
        end
      end

      def reading? = @state == :waiting || @state == :streaming

      # Le dernier bloc attend la fin de l'amont : une pièce coupée après son dernier octet, ou plus
      # longue que l'annonce, ne passe pas pour entière.
      def next_chunk
        length = @lock.synchronize do
          @progress.wait(@lock) while @received == @sent && reading?
          upstream_failed! if @state == :failed
          ended_short! if @received == @sent

          [CHUNK_SIZE, @received - @sent, @size - @sent].min.tap do |length|
            next if @sent + length < @size

            @progress.wait(@lock) while reading?
            upstream_failed! if @state == :failed
          end
        end
        @file.pread(length, @sent)
      rescue Interrupted
        raise
      rescue Exception => error # standard:disable Lint/RescueException
        portal_failed!(error)
      end

      # Les erreurs de la gem sont déjà journalisées et signalées par la frontière, dans le fil.
      def upstream_failed!
        @error.is_a?(Error) ? interrupt!(:upstream_cut, @error) : fail!(@error)
      end

      # La frontière refuse une pièce plus courte que sa taille : ici, ce contrôle aurait sauté.
      def ended_short!
        fail!(Interrupted.new("upstream ended after #{@received} of #{@size} bytes"))
      end

      # Une erreur du portail pendant l'envoi (lecture du fichier, arrêt de Puma). Hors
      # StandardError, elle remonte telle quelle.
      def portal_failed!(error)
        @lock.synchronize { @state = :failed }
        return fail!(error) if error.is_a?(StandardError)

        report(error)
        @outcome, @reason = :failed, reason_for(error)
        raise error
      end

      def fail!(error)
        report(error)
        interrupt!(:failed, error)
      end

      def interrupt!(outcome, error)
        @outcome, @reason = outcome, reason_for(error)
        raise Interrupted, "relay interrupted after #{@sent} bytes sent", cause: error
      end

      # `kill` et non un drapeau : pendant le silence de l'amont, aucun bloc ne viendrait le lire.
      # Les `ensure` de Net::HTTP ferment la connexion. `join` relève ce qui a tué le fil.
      def stop_reading
        return unless @reader&.alive?

        @reader.kill
        @reader.join
      rescue Exception => error # standard:disable Lint/RescueException
        report(error)
      end

      def refused_stage
        return :precheck if @state == :idle

        @first_block_ms ? :trace : :upstream
      end

      def reason_for(error)
        case error
        when IncompleteContent then error.message.to_sym
        when Error then error.class.name.demodulize.underscore.to_sym
        else error.class.name
        end
      end

      def report(error) = Rails.error.report(error, handled: true, context: report_context)

      def report_context = {request_id: @tags[:request_id]}

      # Un corps fermé sans avoir été lu : l'agent était parti avant les en-têtes.
      def log_outcome
        outcome = @outcome || :agent_gone
        reason = @reason || (:before_sending unless @outcome)
        payload = {**@identifiers, outcome:, reason:, stage: @stage, size: @size, received: @received,
                   sent: @sent, first_block_ms: @first_block_ms, elapsed_ms:}.compact
        SemanticLogger.named_tagged(@tags) do
          Rails.logger.public_send(LEVELS.fetch(outcome), "Téléchargement de pièce", **payload)
        end
      end

      def elapsed_ms = ((now - @started_at) * 1000).round

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
