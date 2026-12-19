require 'rails_helper'
require 'tmpdir'

RSpec.describe IsolateJob, type: :job do
  let(:language) { create(:language, compile_cmd: nil, run_cmd: "ruby main.rb", source_file: "main.rb") }
  let(:submission) do
    create(:submission,
           language_id: language.id,
           source_code: "puts 'hi'",
           stdin: "",
           expected_output: "hi\n",
           number_of_runs: 1,
           callback_url: "https://example.test/callback")
  end

  it "runs end-to-end with mocked isolate, uses Dir.exist?, updates columns, and invokes callback" do
    dir = Dir.mktmpdir
    begin
      FileUtils.mkdir_p("#{dir}/box")
      FileUtils.mkdir_p("#{dir}/tmp")

      job = described_class.new
      allow(job).to receive(:`) do |cmd|
        if cmd.include?("--init")
          "#{dir}\n"
        elsif cmd.include?("--run")
          File.binwrite("#{dir}/stdout.txt", "hi\n")
          File.binwrite("#{dir}/stderr.txt", "")
          File.write("#{dir}/metadata.txt", "time:0.012\ntime-wall:0.020\ncg-mem:4096\nexitcode:0\n")
          ""
        elsif cmd.include?("--cleanup")
          FileUtils.rm_rf(dir)
          ""
        else
          ""
        end
      end

      allow(HTTParty).to receive(:put).and_return(double(code: 200))

      job.perform(submission.id)

      submission.reload
      expect(submission.status_id).to eq(Status.ac.id)
      expect(submission.stdout).to eq("hi\n")
      expect(submission.time.to_f).to eq(0.012)
      expect(submission.memory).to eq(4096)
      expect(HTTParty).to have_received(:put).with(
        "https://example.test/callback",
        hash_including(headers: { "Content-Type" => "application/json" }, body: a_string_including(submission.token))
      )
    ensure
      FileUtils.rm_rf(dir) if Dir.exist?(dir)
    end
  end

  it "marks Status.boxerr on StandardError during execution" do
    job = described_class.new
    allow(job).to receive(:initialize_workdir).and_raise(StandardError, "sandbox boom")
    allow(job).to receive(:call_callback)

    job.perform(submission.id)

    submission.reload
    expect(submission.status_id).to eq(Status.boxerr.id)
    expect(submission.message).to eq("sandbox boom")
  end

  it "re-raises ActiveRecord::ConnectionTimeoutError for retry without marking boxerr or calling callback" do
    job = described_class.new
    allow(job).to receive(:initialize_workdir).and_raise(ActiveRecord::ConnectionTimeoutError, "pool timeout")
    allow(job).to receive(:cleanup)
    allow(job).to receive(:call_callback)

    expect { job.perform(submission.id) }.to raise_error(ActiveRecord::ConnectionTimeoutError)

    submission.reload
    expect(submission.status_id).to eq(Status.process.id)
    expect(job).to have_received(:cleanup).with(false)
    expect(job).not_to have_received(:call_callback)
  end

  it "marks Status.boxerr and invokes callback when retry_on exhausts attempts" do
    job = described_class.new(submission.id)
    allow(HTTParty).to receive(:put).and_return(double(code: 200))

    job.send(:handle_terminal_failure, submission.id, ActiveRecord::ConnectionTimeoutError.new("pool timeout"))

    submission.reload
    expect(submission.status_id).to eq(Status.boxerr.id)
    expect(submission.message).to eq("pool timeout")
    expect(HTTParty).to have_received(:put).with(
      "https://example.test/callback",
      hash_including(headers: { "Content-Type" => "application/json" }, body: a_string_including(submission.token))
    )
  end
end
