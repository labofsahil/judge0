class AddPerformanceIndexesToSubmissions < ActiveRecord::Migration[8.1]
  def change
    add_index :submissions, :created_at, order: { created_at: :desc }, if_not_exists: true
    add_index :submissions, :status_id, if_not_exists: true

    # Replace non-unique token index with a unique index so token generation
    # can rely on Postgres uniqueness instead of doing an extra SELECT per insert.
    if index_exists?(:submissions, :token, name: "index_submissions_on_token", unique: false)
      remove_index :submissions, name: "index_submissions_on_token"
      add_index :submissions, :token, unique: true, name: "index_submissions_on_token"
    elsif !index_exists?(:submissions, :token, unique: true)
      add_index :submissions, :token, unique: true
    end
  end
end
