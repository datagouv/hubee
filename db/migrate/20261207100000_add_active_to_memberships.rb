# frozen_string_literal: true

class AddActiveToMemberships < ActiveRecord::Migration[8.1]
  def change
    # Désactivé, le rattachement reste, avec ses habilitations et son historique, mais n'ouvre plus de
    # session : le retirer effacerait ce qu'on voudra peut-être lui rendre.
    add_column :memberships, :active, :boolean, default: true, null: false
  end
end
