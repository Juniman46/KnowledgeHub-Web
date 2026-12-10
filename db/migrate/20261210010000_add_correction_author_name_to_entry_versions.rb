class AddCorrectionAuthorNameToEntryVersions < ActiveRecord::Migration[8.1]
  def change
    add_column :entry_versions, :correction_author_name, :text
  end
end
