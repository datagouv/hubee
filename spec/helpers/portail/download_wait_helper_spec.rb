# frozen_string_literal: true

require "rails_helper"

# Ce que la fenêtre d'attente dit d'un téléchargement, décidé à l'affichage d'après sa taille : une
# fourchette plutôt qu'un compte à rebours, l'estimation ne reposant que sur un débit moyen.
RSpec.describe Portail::DownloadWaitHelper, type: :helper do
  let(:second) { Portail::DownloadWaitHelper::PREPARATION_RATE }

  describe "#download_wait_range" do
    it "names the range the estimated preparation falls in" do
      expect(helper.download_wait_range(second * 59)).to eq("moins d'une minute")
      expect(helper.download_wait_range(second * 60)).to eq("1 à 2 minutes")
      expect(helper.download_wait_range(second * 120)).to eq("2 à 5 minutes")
      expect(helper.download_wait_range(second * 300)).to eq("plusieurs minutes")
    end

    it "names no range for an unknown size" do
      expect(helper.download_wait_range(nil)).to be_nil
    end
  end

  describe "#download_wait_fallback_ms" do
    it "waits three times the estimate, never less than two minutes" do
      expect(helper.download_wait_fallback_ms(second * 10)).to eq(120_000)
      expect(helper.download_wait_fallback_ms(second * 100)).to eq(300_000)
    end

    it "waits the minimum for an unknown size" do
      expect(helper.download_wait_fallback_ms(nil)).to eq(120_000)
    end
  end

  describe "#download_wait_overdue_ms" do
    it "ends at the upper bound of the range" do
      expect(helper.download_wait_overdue_ms(second * 59)).to eq(60_000)
      expect(helper.download_wait_overdue_ms(second * 60)).to eq(120_000)
      expect(helper.download_wait_overdue_ms(second * 120)).to eq(300_000)
    end

    it "has no bound for several minutes or an unknown size" do
      expect(helper.download_wait_overdue_ms(second * 300)).to be_nil
      expect(helper.download_wait_overdue_ms(nil)).to be_nil
    end
  end

  describe "#download_wait_link_data" do
    it "wires the link to the waiting dialog, with what it says of the download" do
      expect(helper.download_wait_link_data(kind: "piece", name: "recue.pdf", byte_size: second * 59)).to eq(
        turbo: false, action: "click->download-wait#start", download_wait_target: "link",
        download_wait_kind_param: "piece", download_wait_name_param: "recue.pdf",
        download_wait_range_param: "moins d'une minute", download_wait_fallback_param: 177_000,
        download_wait_overdue_param: 60_000
      )
    end

    it "leaves out what an unknown size cannot tell" do
      expect(helper.download_wait_link_data(kind: "piece", name: "recue.pdf", byte_size: nil)).to eq(
        turbo: false, action: "click->download-wait#start", download_wait_target: "link",
        download_wait_kind_param: "piece", download_wait_name_param: "recue.pdf",
        download_wait_fallback_param: 120_000
      )
    end
  end
end
