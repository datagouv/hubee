# frozen_string_literal: true

require "rails_helper"

RSpec.describe Portail::NoticeHelper, type: :helper do
  around do |example|
    originals = ENV.to_h.slice("NOTICE_TITLE", "NOTICE_DESCRIPTION", "NOTICE_TYPE")
    example.run
  ensure
    %w[NOTICE_TITLE NOTICE_DESCRIPTION NOTICE_TYPE].each { ENV[it] = originals[it] }
  end

  describe "#notice_title" do
    titles = {
      "unset" => {value: nil, expected: nil},
      "empty" => {value: "", expected: nil},
      "blank" => {value: "  ", expected: nil},
      "filled" => {value: "Maintenance prévue", expected: "Maintenance prévue"}
    }

    titles.each do |label, title|
      it "returns #{title[:expected].inspect} when NOTICE_TITLE is #{label}" do
        ENV["NOTICE_TITLE"] = title[:value]

        expect(helper.notice_title).to eq(title[:expected])
      end
    end
  end

  describe "#notice_description" do
    descriptions = {
      "unset" => {value: nil, expected: nil},
      "blank" => {value: "  ", expected: nil},
      "filled" => {value: "Le portail sera indisponible.", expected: "Le portail sera indisponible."}
    }

    descriptions.each do |label, description|
      it "returns #{description[:expected].inspect} when NOTICE_DESCRIPTION is #{label}" do
        ENV["NOTICE_DESCRIPTION"] = description[:value]

        expect(helper.notice_description).to eq(description[:expected])
      end
    end
  end

  describe "#notice_type" do
    types = {
      "unset" => {value: nil, expected: "info"},
      "empty" => {value: "", expected: "info"},
      "info" => {value: "info", expected: "info"},
      "warning" => {value: "warning", expected: "warning"},
      "alert" => {value: "alert", expected: "alert"},
      "reserved to weather alerts" => {value: "weather-red", expected: "info"},
      "unknown" => {value: "rouge", expected: "info"}
    }

    types.each do |label, type|
      it "returns #{type[:expected]} when NOTICE_TYPE is #{label}" do
        ENV["NOTICE_TYPE"] = type[:value]

        expect(helper.notice_type).to eq(type[:expected])
      end
    end
  end
end
