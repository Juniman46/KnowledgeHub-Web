class AddConsultationThreads < ActiveRecord::Migration[8.1]
  def change
    # A reference is always to the immediate source. Only an explicit continuation joins its thread.
    add_reference :records, :consultation_thread, foreign_key: { to_table: :records, on_delete: :nullify }
  end
end
