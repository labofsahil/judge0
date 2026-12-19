require 'rails_helper'

RSpec.describe HealthController, type: :controller do
  describe "GET #workers" do
    it "reports thread-consistent counts and excludes stopping processes from available/idle" do
      active_proc = double("Sidekiq::Process", queues: ["default"], stopping?: false)
      allow(active_proc).to receive(:[]).with("busy").and_return(1)
      allow(active_proc).to receive(:[]).with("concurrency").and_return(4)

      stopping_proc = double("Sidekiq::Process", queues: ["default"], stopping?: true)
      allow(stopping_proc).to receive(:[]).with("busy").and_return(3)
      allow(stopping_proc).to receive(:[]).with("concurrency").and_return(4)

      process_set = double("Sidekiq::ProcessSet", to_a: [active_proc, stopping_proc])
      queue = double("Sidekiq::Queue", name: "default", size: 7)
      allow(Sidekiq::ProcessSet).to receive(:new).and_return(process_set)
      allow(Sidekiq::Queue).to receive(:all).and_return([queue])

      get :workers
      json = JSON.parse(response.body)
      expect(response).to be_successful
      expect(json).to eq([
        {
          "queue" => "default",
          "size" => 7,
          "available" => 3,
          "idle" => 3,
          "working" => 4,
          "paused" => 0,
          "stopping" => 1
        }
      ])
    end
  end
end
