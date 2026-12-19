require 'rails_helper'

RSpec.describe InfoController, type: :controller do
  describe "GET #statistics" do
    it "returns aggregated stats and refreshes language names when invalidated" do
      lang = create(:language, name: "Ruby Test")
      create(:submission, language_id: lang.id, status_id: Status.ac.id)

      get :statistics
      expect(response).to be_successful
      json = JSON.parse(response.body)
      expect(json["submissions"]["total"]).to eq(1)
      expect(json["languages"]).to eq([{ "language" => { "id" => lang.id, "name" => "Ruby Test" }, "count" => 1 }])
      expect(json["database"]).to include("size_pretty", "size_in_bytes")

      lang.update!(name: "Ruby Updated")
      get :statistics, params: { invalidate_cache: "true" }
      refreshed = JSON.parse(response.body)
      expect(refreshed["languages"]).to eq([{ "language" => { "id" => lang.id, "name" => "Ruby Updated" }, "count" => 1 }])
    end
  end
end
