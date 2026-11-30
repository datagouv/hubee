# frozen_string_literal: true

require "rails_helper"

RSpec.describe API::Internal::V1::StringValidator do
  # Un objet qui rend la valeur reçue telle quelle, comme les forms qui lisent le JSON brut.
  def record_with(value)
    Class.new do
      include ActiveModel::Validations

      validates_with API::Internal::V1::StringValidator, attributes: %i[name]

      define_method(:read_attribute_for_validation) { |_attribute| value }
    end.new
  end

  {
    "a string" => {value: "Alice", details: {}},
    "an empty string" => {value: "", details: {}},
    "null, which the rules of the field judge" => {value: nil, details: {}},
    "a number" => {value: 42, details: {name: [{error: :not_a_string}]}},
    "a list of strings" => {value: ["Alice"], details: {name: [{error: :not_a_string}]}},
    "an object" => {value: {}, details: {name: [{error: :not_a_string}]}},
    "a boolean" => {value: true, details: {name: [{error: :not_a_string}]}}
  }.each do |case_name, data|
    it "judges #{case_name}" do
      record = record_with(data[:value]).tap(&:validate)

      expect(record.errors.details).to eq(data[:details])
    end
  end
end
