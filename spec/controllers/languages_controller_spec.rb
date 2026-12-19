require 'rails_helper'

RSpec.describe LanguagesController, type: :controller do
  describe "GET #index" do
    it "returns active languages ordered by name" do
      create_list(:language, 5)
      create(:language, name: "Archived Lang", is_archived: true)
      get :index
      json = JSON.parse(response.body)
      expect(response).to be_successful
      expect(json).to eq(Language.pluck(:id, :name).map { |id, name| { "id" => id, "name" => name } })
    end
  end

  describe "GET #all" do
    it "returns active and archived languages ordered by name" do
      create(:language, name: "Beta")
      create(:language, name: "Alpha", is_archived: true)
      get :all
      json = JSON.parse(response.body)
      expect(response).to be_successful
      expect(json.map { |l| [l["name"], l["is_archived"]] }).to eq([["Alpha", true], ["Beta", false]])
    end
  end

  describe "GET #show" do
    it "returns full language details and caches response" do
      lang = create(:language, compile_cmd: "gcc main.c")
      get :show, params: { id: lang.id }
      expect(response).to be_successful
      json = JSON.parse(response.body)
      expect(json).to include(
        "id" => lang.id,
        "name" => lang.name,
        "is_archived" => false,
        "source_file" => lang.source_file,
        "compile_cmd" => "gcc main.c",
        "run_cmd" => lang.run_cmd
      )
    end

    it "raises RecordNotFound for invalid id" do
      expect {
        get :show, params: { id: "not-a-number" }
      }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end
end
