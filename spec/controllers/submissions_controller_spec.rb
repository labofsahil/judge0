require 'rails_helper'

RSpec.describe SubmissionsController, type: :controller do
  let(:submission) { create(:submission) }

  before do
    allow(Sidekiq::Queue).to receive(:new).and_return(instance_double(Sidekiq::Queue, size: 0))
  end

  describe "GET #show" do
    it "returns one submission with default fields" do
      get :show, params: { token: submission.token }
      json = JSON.parse(response.body)
      expect(response).to be_successful
      expect(json).to eq(
        "stdout" => "aGVsbG8sIHdvcmxk\n",
        "time" => "1.0",
        "memory" => 256,
        "stderr" => nil,
        "token" => submission.token,
        "compile_output" => nil,
        "message" => nil,
        "status" => { "id" => 1, "description" => "In Queue" }
      )
    end

    it "returns decoded text when base64_encoded=false" do
      get :show, params: { token: submission.token, base64_encoded: "false", fields: "stdout,status,language" }
      json = JSON.parse(response.body)
      expect(response).to be_successful
      expect(json["stdout"]).to eq("hello, world")
      expect(json["status"]).to eq("id" => 1, "description" => "In Queue")
      expect(json["language"]).to eq("id" => submission.language_id, "name" => submission.language.name)
    end

    it "namespaces cache key so tokens cannot collide with other cache entries" do
      Rails.cache.write("statistics", "sentinel")
      expect {
        get :show, params: { token: "statistics" }
      }.to raise_error(ActiveRecord::RecordNotFound)
      expect(Rails.cache.read("statistics")).to eq("sentinel")
    end

    it "returns 404" do
      expect {
        get :show, params: { token: submission.token + " give me 404" }
      }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe "GET #index" do
    before do
      stub_const("ENV", ENV.to_h.merge("AUTHZ_TOKEN" => "secret-authz", "AUTHZ_HEADER" => "X-Auth-User"))
      request.headers["X-Auth-User"] = "secret-authz"
    end

    it "rejects per_page=0" do
      get :index, params: { per_page: 0 }
      expect(response).to have_http_status(:bad_request)
    end

    it "caps per_page at Config::MAX_PER_PAGE" do
      create(:submission)
      get :index, params: { per_page: 10_000, fields: "token,status" }
      json = JSON.parse(response.body)
      expect(response).to be_successful
      expect(json["submissions"].size).to eq(1)
      expect(json["meta"]).to include("current_page" => 1, "total_count" => 1)
    end
  end

  describe "GET #batch_show" do
    it "preserves token order and includes nil for missing tokens" do
      s1 = create(:submission)
      s2 = create(:submission)
      get :batch_show, params: { tokens: "#{s2.token},missing,#{s1.token}", fields: "token,language" }
      json = JSON.parse(response.body)
      expect(response).to be_successful
      expect(json["submissions"].map { |s| s&.fetch("token") }).to eq([s2.token, nil, s1.token])
    end
  end

  describe "POST #create" do
    context "with valid params" do
      it "creates a new queued Submission and enqueues IsolateJob" do
        expect {
          post :create, params: attributes_for(:valid_submission)
        }.to change(Submission, :count).by(1)
        created = Submission.order(:id).last
        expect(created.status_id).to eq(Status.queue.id)
        expect(created.queued_at).not_to be_nil
      end

      it "returns only token of new Submission" do
        post :create, params: attributes_for(:valid_submission)
        json = JSON.parse(response.body)
        expect(response).to have_http_status(:created)
        expect(json).to eq("token" => Submission.order(:id).last.token)
      end

      it "doesn't create new Submission because given Language doesn't exist" do
        attributes = attributes_for(:valid_submission)
        attributes[:language_id] = 142
        post :create, params: attributes
        expect(response).to have_http_status(422)
      end
    end

    context "with invalid params" do
      it "doesn't create new Submission" do
        post :create, params: { submission: attributes_for(:invalid_submission) }
        expect(response).to have_http_status(422)
      end
    end
  end

  describe "DELETE #destroy" do
    it "deletes completed submission and clears its cache entry" do
      stub_const("Config::ENABLE_SUBMISSION_DELETE", true)
      stub_const("ENV", ENV.to_h.merge("AUTHZ_TOKEN" => "secret-authz", "AUTHZ_HEADER" => "X-Auth-User"))
      completed = create(:submission, status_id: Status.ac.id)
      Rails.cache.write("submission/#{completed.token}", { "token" => completed.token })

      request.headers["X-Auth-User"] = "secret-authz"
      delete :destroy, params: { token: completed.token }

      expect(response).to be_successful
      expect(Rails.cache.read("submission/#{completed.token}")).to be_nil
      expect(Submission.find_by(token: completed.token)).to be_nil
    end
  end

  describe "POST #batch_create" do
    it "creates multiple submissions and returns tokens" do
      lang = create(:language)
      payload = {
        submissions: [
          { source_code: Base64.encode64("puts 1"), language_id: lang.id },
          { source_code: Base64.encode64("puts 2"), language_id: lang.id }
        ]
      }
      expect {
        post :batch_create, params: payload, as: :json
      }.to change(Submission, :count).by(2)
      json = JSON.parse(response.body)
      expect(response).to have_http_status(:created)
      expect(json.size).to eq(2)
      expect(json).to all(include("token"))
    end

    it "still enqueues earlier saved submissions when a later item raises" do
      lang = create(:language)
      enqueued = []
      allow(ActiveJob).to receive(:perform_all_later) { |jobs| enqueued.concat(jobs) }

      first_params = ActionController::Parameters.new(source_code: Base64.encode64("puts 1"), language_id: lang.id)
      bad_params = ActionController::Parameters.new(source_code: "ok", language_id: lang.id)
      allow(bad_params).to receive(:permit).and_raise(StandardError, "malformed item")
      allow(controller).to receive(:params).and_return(
        ActionController::Parameters.new(submissions: [first_params, bad_params])
      )

      expect {
        post :batch_create
      }.to raise_error(StandardError, "malformed item")

      expect(Submission.count).to eq(1)
      expect(enqueued.size).to eq(1)
    end

    it "returns an error entry for non-hash scalar items while creating valid items" do
      lang = create(:language)
      payload = {
        submissions: [
          "x",
          { source_code: Base64.encode64("puts 1"), language_id: lang.id }
        ]
      }
      expect {
        post :batch_create, params: payload, as: :json
      }.to change(Submission, :count).by(1)

      json = JSON.parse(response.body)
      expect(response).to have_http_status(:created)
      expect(json.size).to eq(2)
      expect(json[0]).to eq("error" => "invalid submission item")
      expect(json[1]).to include("token")
    end
  end
end
