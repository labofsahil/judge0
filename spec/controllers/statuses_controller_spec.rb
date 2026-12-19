require 'rails_helper'

RSpec.describe StatusesController, type: :controller do
  describe "GET #index" do
    it "returns all statuses" do
      get :index
      json = JSON.parse(response.body)
      expect(response).to be_successful
      expect(json).to eq(Status.all.map { |s| { "id" => s.id, "description" => s.name } })
    end
  end
end
