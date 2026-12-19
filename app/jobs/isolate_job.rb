require "shellwords"

class IsolateJob < ApplicationJob
  QUEUE_NAME = (ENV["JUDGE0_VERSION"].presence || "default").downcase.freeze

  retry_on ActiveRecord::ConnectionTimeoutError, wait: 0.1.seconds, attempts: 20 do |job, error|
    job.send(:handle_terminal_failure, job.arguments.first, error)
  end
  retry_on RuntimeError, wait: 0.1.seconds, attempts: 100

  queue_as QUEUE_NAME

  STDIN_FILE_NAME = "stdin.txt"
  STDOUT_FILE_NAME = "stdout.txt"
  STDERR_FILE_NAME = "stderr.txt"
  METADATA_FILE_NAME = "metadata.txt"
  ADDITIONAL_FILES_ARCHIVE_FILE_NAME = "additional_files.zip"

  attr_reader :submission, :cgroups,
              :box_id, :workdir, :boxdir, :tmpdir,
              :source_file, :stdin_file, :stdout_file,
              :stderr_file, :metadata_file, :additional_files_archive_file

  def perform(submission_id)
    retrying = false
    @submission = Submission.find(submission_id)
    started_at = Time.current
    execution_host = ENV["HOSTNAME"]
    submission.update_columns(
      status_id: Status.process.id,
      started_at: started_at,
      execution_host: execution_host,
      updated_at: started_at
    )
    submission.status_id = Status.process.id
    submission.started_at = started_at
    submission.execution_host = execution_host

    time = []
    memory = []

    submission.number_of_runs.times do
      initialize_workdir
      if compile == :failure
        cleanup
        return
      end
      run
      verify

      time << submission.time.to_f
      memory << submission.memory.to_f

      cleanup
      break if submission.status_id != Status.ac.id
    end

    submission.time = time.sum / time.size
    submission.memory = memory.sum / memory.size
    persist_execution_result
  rescue ActiveRecord::ConnectionTimeoutError
    retrying = true
    cleanup(false)
    raise
  rescue StandardError => e
    raise unless submission

    mark_boxerr(e)
    cleanup(false)
  ensure
    call_callback unless retrying
  end

  private

  def mark_boxerr(error)
    finished_at = Time.current
    submission.update_columns(
      message: error.message,
      status_id: Status.boxerr.id,
      finished_at: finished_at,
      updated_at: finished_at
    )
    submission.message = error.message
    submission.status_id = Status.boxerr.id
    submission.finished_at = finished_at
  end

  def handle_terminal_failure(submission_id, error)
    @submission ||= Submission.find_by(id: submission_id)
    return unless submission

    mark_boxerr(error)
    call_callback
  rescue StandardError => e
    Rails.logger.error("Failed to persist terminal failure for submission #{submission_id}: #{e.class}: #{e.message}")
    raise
  end

  def initialize_workdir
    @box_id = submission.id % 2_147_483_647
    @cgroups = (!submission.enable_per_process_and_thread_time_limit || !submission.enable_per_process_and_thread_memory_limit) ? "--cg" : ""
    @workdir = `isolate #{cgroups} -b #{box_id} --init`.chomp
    raise "Failed to initialize isolate sandbox #{box_id}" if @workdir.empty?
    @boxdir = "#{workdir}/box"
    @tmpdir = "#{workdir}/tmp"
    @source_file = "#{boxdir}/#{submission.language.source_file}"
    @stdin_file = "#{workdir}/#{STDIN_FILE_NAME}"
    @stdout_file = "#{workdir}/#{STDOUT_FILE_NAME}"
    @stderr_file = "#{workdir}/#{STDERR_FILE_NAME}"
    @metadata_file = "#{workdir}/#{METADATA_FILE_NAME}"
    @additional_files_archive_file = "#{boxdir}/#{ADDITIONAL_FILES_ARCHIVE_FILE_NAME}"

    initialize_files([stdin_file, stdout_file, stderr_file, metadata_file])

    File.binwrite(source_file, submission.source_code.to_s) unless submission.is_project
    File.binwrite(stdin_file, submission.stdin.to_s)

    extract_archive
  end

  def initialize_files(files)
    escaped = files.map { |f| Shellwords.escape(f) }.join(" ")
    `sudo touch #{escaped} && sudo chown $(whoami): #{escaped}`
  end

  def extract_archive
    return unless submission.additional_files?

    File.binwrite(additional_files_archive_file, submission.additional_files)

    command = "isolate #{cgroups} " \
              "-s " \
              "-b #{box_id} " \
              "--stderr-to-stdout " \
              "-t 2 " \
              "-x 1 " \
              "-w 4 " \
              "-k #{Config::MAX_STACK_LIMIT} " \
              "-p#{Config::MAX_MAX_PROCESSES_AND_OR_THREADS} " \
              "#{submission.enable_per_process_and_thread_time_limit ? (cgroups.present? ? '--no-cg-timing' : '') : '--cg-timing'} " \
              "#{submission.enable_per_process_and_thread_memory_limit ? '-m ' : '--cg-mem='}#{Config::MAX_MEMORY_LIMIT} " \
              "-f #{Config::MAX_EXTRACT_SIZE} " \
              "--run " \
              "-- /usr/bin/unzip -n -qq #{ADDITIONAL_FILES_ARCHIVE_FILE_NAME}"

    Rails.logger.info("[#{Time.current}] Extracting archive for submission #{submission.token} (#{submission.id}): #{command.squeeze(' ')}")
    `#{command}`

    File.delete(additional_files_archive_file) if File.exist?(additional_files_archive_file)
  end

  def compile
    unless submission.is_project
      return :success unless submission.language.compile_cmd
    end

    compile_script = "#{boxdir}/compile.sh"

    if submission.is_project
      found_script = [compile_script, "#{boxdir}/compile"].find { |f| File.file?(f) }
      return :success unless found_script

      compile_script = found_script
    else
      # Strip shell metacharacters and substitute safely (avoids % format errors).
      compiler_options = submission.compiler_options.to_s.strip.encode("UTF-8", invalid: :replace).gsub(/[$&;<>|`]/, "")
      compile_cmd = submission.language.compile_cmd.to_s
      rendered_cmd = compile_cmd.include?("%s") ? compile_cmd.sub("%s", compiler_options) : compile_cmd
      File.write(compile_script, rendered_cmd)
    end

    compile_output_file = "#{workdir}/compile_output.txt"
    initialize_files([compile_output_file])

    command = "isolate #{cgroups} " \
              "-s " \
              "-b #{box_id} " \
              "-M #{Shellwords.escape(metadata_file)} " \
              "--stderr-to-stdout " \
              "-i /dev/null " \
              "-t #{Config::MAX_CPU_TIME_LIMIT} " \
              "-x 0 " \
              "-w #{Config::MAX_WALL_TIME_LIMIT} " \
              "-k #{Config::MAX_STACK_LIMIT} " \
              "-p#{Config::MAX_MAX_PROCESSES_AND_OR_THREADS} " \
              "#{submission.enable_per_process_and_thread_time_limit ? (cgroups.present? ? '--no-cg-timing' : '') : '--cg-timing'} " \
              "#{submission.enable_per_process_and_thread_memory_limit ? '-m ' : '--cg-mem='}#{Config::MAX_MEMORY_LIMIT} " \
              "-f #{Config::MAX_MAX_FILE_SIZE} " \
              "-E HOME=/tmp " \
              "-E PATH=\"/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\" " \
              "-E LANG -E LANGUAGE -E LC_ALL -E JUDGE0_HOMEPAGE -E JUDGE0_SOURCE_CODE -E JUDGE0_MAINTAINER -E JUDGE0_VERSION " \
              "-d /etc:noexec " \
              "--run " \
              "-- /bin/bash #{Shellwords.escape(File.basename(compile_script))} > #{Shellwords.escape(compile_output_file)}"

    Rails.logger.info("[#{Time.current}] Compiling submission #{submission.token} (#{submission.id}): #{command.squeeze(' ')}")
    `#{command}`
    process_status = $?

    compile_output = File.binread(compile_output_file)
    compile_output = nil if compile_output.empty?
    submission.compile_output = compile_output

    metadata = get_metadata
    reset_metadata_file

    files_to_remove = [compile_output_file]
    files_to_remove << compile_script unless submission.is_project
    escaped_remove = files_to_remove.map { |f| Shellwords.escape(f) }.join(" ")
    `sudo rm -rf #{escaped_remove}`

    return :success if process_status&.success?

    if metadata[:status] == "TO"
      submission.compile_output = "Compilation time limit exceeded."
    end

    submission.finished_at = Time.current
    submission.time = nil
    submission.wall_time = nil
    submission.memory = nil
    submission.stdout = nil
    submission.stderr = nil
    submission.exit_code = nil
    submission.exit_signal = nil
    submission.message = nil
    submission.status_id = Status.ce.id
    persist_execution_result

    :failure
  end

  def run
    run_script = "#{boxdir}/run.sh"
    found_script = [run_script, "#{boxdir}/run"].find { |f| File.file?(f) }
    run_script = found_script if found_script

    unless submission.is_project
      # gsub is mandatory to block shell metacharacters.
      command_line_arguments = submission.command_line_arguments.to_s.strip.encode("UTF-8", invalid: :replace).gsub(/[$&;<>|`]/, "")
      File.write(run_script, "#{submission.language.run_cmd} #{command_line_arguments}")
    end

    command = "isolate #{cgroups} " \
              "-s " \
              "-b #{box_id} " \
              "-M #{Shellwords.escape(metadata_file)} " \
              "#{submission.redirect_stderr_to_stdout ? '--stderr-to-stdout' : ''} " \
              "#{submission.enable_network ? '--share-net' : ''} " \
              "-t #{submission.cpu_time_limit} " \
              "-x #{submission.cpu_extra_time} " \
              "-w #{submission.wall_time_limit} " \
              "-k #{submission.stack_limit} " \
              "-p#{submission.max_processes_and_or_threads} " \
              "#{submission.enable_per_process_and_thread_time_limit ? (cgroups.present? ? '--no-cg-timing' : '') : '--cg-timing'} " \
              "#{submission.enable_per_process_and_thread_memory_limit ? '-m ' : '--cg-mem='}#{submission.memory_limit} " \
              "-f #{submission.max_file_size} " \
              "-E HOME=/tmp " \
              "-E PATH=\"/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\" " \
              "-E LANG -E LANGUAGE -E LC_ALL -E JUDGE0_HOMEPAGE -E JUDGE0_SOURCE_CODE -E JUDGE0_MAINTAINER -E JUDGE0_VERSION " \
              "-d /etc:noexec " \
              "--run " \
              "-- /bin/bash #{Shellwords.escape(File.basename(run_script))} " \
              "< #{Shellwords.escape(stdin_file)} > #{Shellwords.escape(stdout_file)} 2> #{Shellwords.escape(stderr_file)}"

    Rails.logger.info("[#{Time.current}] Running submission #{submission.token} (#{submission.id}): #{command.squeeze(' ')}")
    `#{command}`

    `sudo rm -f #{Shellwords.escape(run_script)}` unless submission.is_project
  end

  def verify
    submission.finished_at = Time.current

    metadata = get_metadata

    program_stdout = File.binread(stdout_file)
    program_stdout = nil if program_stdout.empty?

    program_stderr = File.binread(stderr_file)
    program_stderr = nil if program_stderr.empty?

    submission.time = metadata[:time]
    submission.wall_time = metadata[:"time-wall"]
    submission.memory = cgroups.present? ? metadata[:"cg-mem"] : metadata[:"max-rss"]
    submission.stdout = program_stdout
    submission.stderr = program_stderr
    submission.exit_code = metadata[:exitcode]&.to_i || 0
    submission.exit_signal = metadata[:exitsig]&.to_i
    submission.message = metadata[:message]
    submission.status_id = determine_status(metadata[:status], submission.exit_signal).id

    if submission.status_id == Status.boxerr.id &&
       (
         submission.message.to_s.match?(/^execve\(.+\): Exec format error$/) ||
         submission.message.to_s.match?(/^execve\(.+\): No such file or directory$/) ||
         submission.message.to_s.match?(/^execve\(.+\): Permission denied$/)
       )
      submission.status_id = Status.exeerr.id
    end
  end

  def persist_execution_result
    submission.update_columns(
      status_id: submission.status_id,
      finished_at: submission.finished_at,
      time: submission.time,
      wall_time: submission.wall_time,
      memory: submission.memory,
      stdout: submission[:stdout],
      stderr: submission[:stderr],
      compile_output: submission[:compile_output],
      exit_code: submission.exit_code,
      exit_signal: submission.exit_signal,
      message: submission.message,
      updated_at: Time.current
    )
  end

  def cleanup(raise_exception = true)
    return if workdir.blank? || boxdir.blank? || tmpdir.blank?

    escaped_targets = [stdin_file, stdout_file, stderr_file, metadata_file].map { |f| Shellwords.escape(f) }.join(" ")
    `sudo chown -R $(whoami): #{Shellwords.escape(boxdir)} && sudo rm -rf #{Shellwords.escape(boxdir)}/* #{Shellwords.escape(tmpdir)}/* #{escaped_targets}`
    `isolate #{cgroups} -b #{box_id} --cleanup`
    raise "Cleanup of sandbox #{box_id} failed." if raise_exception && Dir.exist?(workdir)
  rescue StandardError => e
    raise if raise_exception

    Rails.logger.warn("Best-effort sandbox cleanup failed for box #{box_id}: #{e.class}: #{e.message}")
  end

  def reset_metadata_file
    escaped = Shellwords.escape(metadata_file)
    `sudo rm -rf #{escaped} && sudo touch #{escaped} && sudo chown $(whoami): #{escaped}`
  end

  def call_callback
    return unless submission&.callback_url.present?

    serialized_submission = SubmissionBlueprint.render(
      submission,
      fields: SubmissionBlueprint.default_fields,
      base64_encoded: true
    )

    Config::CALLBACKS_MAX_TRIES.times do |attempt|
      begin
        HTTParty.put(
          submission.callback_url,
          body: serialized_submission,
          headers: { "Content-Type" => "application/json" },
          timeout: Config::CALLBACKS_TIMEOUT
        )
        break
      rescue StandardError => e
        Rails.logger.warn("Callback attempt #{attempt + 1} failed for #{submission.token}: #{e.class}: #{e.message}")
      end
    end
  rescue StandardError => e
    Rails.logger.warn("Callback failed for #{submission&.token}: #{e.class}: #{e.message}")
  end

  def get_metadata
    File.read(metadata_file).each_line(chomp: true).each_with_object({}) do |line, metadata|
      key, value = line.split(":", 2)
      metadata[key.to_sym] = value if key
    end
  end

  def determine_status(status, exit_signal)
    case status
    when "TO" then Status.tle
    when "SG" then Status.find_runtime_error_by_status_code(exit_signal)
    when "RE" then Status.nzec
    when "XX" then Status.boxerr
    else
      if submission.expected_output.nil? || strip(submission.expected_output) == strip(submission.stdout)
        Status.ac
      else
        Status.wa
      end
    end
  end

  def strip(text)
    return nil unless text

    text.split("\n").map(&:rstrip).join("\n").rstrip
  rescue ArgumentError
    text
  end
end
