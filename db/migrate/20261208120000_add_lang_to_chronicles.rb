class AddLangToChronicles < ActiveRecord::Migration[8.1]
  def up
    add_column :chronicles, :lang, :string

    # Chronicles written before this column record their language only in the prompt's last line.
    execute <<~SQL
      UPDATE chronicles SET lang = CASE
        WHEN prompt LIKE '%Write the chronicle in Polish.%' THEN 'pl'
        WHEN prompt LIKE '%Write the chronicle in English.%' THEN 'en'
      END
    SQL
  end

  def down
    remove_column :chronicles, :lang
  end
end
