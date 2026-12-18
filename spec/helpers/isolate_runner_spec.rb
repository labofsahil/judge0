require 'rails_helper'

RSpec.describe IsolateRunner do
  describe ".perform_now" do
    it "bypasses ActiveRecord QueryCache and returns once submission leaves waiting statuses" do
      submission = create(:submission, status_id: Status.queue.id)
      slept = []

      Submission.cache do
        allow(described_class).to receive(:sleep) do |duration|
          slept << duration
          if slept.size == 2
            # Simulate an out-of-band Sidekiq worker update after the first poll cached status_id = 1.
            Submission.connection.execute("UPDATE submissions SET status_id = #{Status.ac.id} WHERE id = #{submission.id}")
          end
        end

        described_class.perform_now(submission, enqueue: false)
      end

      expect(slept).to eq([0.05, 0.05])
    end
  end
end
