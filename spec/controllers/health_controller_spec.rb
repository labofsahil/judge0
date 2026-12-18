require 'rails_helper'

RSpec.describe HealthController, type: :controller do
  describe "GET #workers" do
    it "computes idle and working thread counts from integer busy field" do
      idle_proc = double("Sidekiq::Process", queues: ["default"], stopping?: false)
      allow(idle_proc).to receive(:[]).with("busy").and_return(0)
      allow(idle_proc).to receive(:[]).with("concurrency").and_return(4)

      busy_proc = double("Sidekiq::Process", queues: ["default"], stopping?: true)
      allow(busy_proc).to receive(:[]).with("busy").and_return(3)
      allow(busy_proc).to receive(:[]).with("concurrency").and_return(4)

      queue = double("Sidekiq::Queue", name: "default", size: 7)
      allow(Sidekiq::ProcessSet).to receive(:new).and_return([idle_proc, busy_proc])
      allow(Sidekiq::Queue).to receive(:all).and_return([queue])

      get :workers
      json = JSON.parse(response.body)
      expect(response).to be_successful
      expect(json).to eq([
        {
          "queue" => "default",
          "size" => 7,
          "available" => 5,
          "idle" => 5,
          "working" => 3,
          "paused" => 1
        }
      ])
    end
  end
end
