class InfoController < ApplicationController
  def system_info
    render json: SystemInfo.sys_info
  end

  def config_info
    render json: Config.config_info
  end

  def about
    render json: {
      version: ENV["JUDGE0_VERSION"],
      homepage: ENV["JUDGE0_HOMEPAGE"],
      source_code: ENV["JUDGE0_SOURCE_CODE"],
      maintainer: ENV["JUDGE0_MAINTAINER"]
    }
  end

  def version
    render plain: ENV["JUDGE0_VERSION"]
  end

  def license
    @license ||= self.class.license_text
    render plain: @license
  end

  def isolate
    @isolate ||= self.class.isolate_version
    render plain: @isolate
  end

  def statistics
    JsonCache.delete("statistics") if params[:invalidate_cache] == "true"
    cache_duration = 10.minutes

    json = JsonCache.fetch("statistics", expires_in: cache_duration, l1_ttl: 5) do
      language_names = Language.unscoped.pluck(:id, :name).to_h

      count_by_language = Submission.unscoped.group(:language_id).count.map do |language_id, count|
        {
          language: {
            id: language_id,
            name: language_names[language_id]
          },
          count: count
        }
      end.sort_by! { |x| -x[:count] }

      status_counts = Submission.unscoped.group(:status_id).count
      count_by_status = status_counts.map do |status_id, count|
        {
          status: {
            id: status_id,
            name: Status.find_by(id: status_id)&.name || "Unknown"
          },
          count: count
        }
      end.sort_by! { |x| -x[:count] }

      total_submissions = status_counts.values.sum

      now = Time.current
      today = now.to_date
      range_start = (today - 30).beginning_of_day
      last_30_days = Submission.unscoped.where("created_at >= ?", range_start).group("created_at::DATE").count
      last_30_days_result = {}
      (today - 1).downto(today - 30) do |day|
        last_30_days_result[day] = last_30_days[day] || 0
      end

      database_size = ActiveRecord::Base.connection.select_one(
        "SELECT pg_size_pretty(pg_database_size(current_database())) AS size_pretty, " \
        "pg_database_size(current_database()) AS size_in_bytes"
      )

      Oj.dump({
        created_at: now,
        cached_until: now + cache_duration,
        submissions: {
          total: total_submissions,
          today: last_30_days[today] || 0,
          last_30_days: last_30_days_result
        },
        languages: count_by_language,
        statuses: count_by_status,
        database: {
          size_pretty: database_size["size_pretty"],
          size_in_bytes: database_size["size_in_bytes"]
        }
      })
    end

    render body: json, content_type: "application/json"
  end

  def self.license_text
    @license_text ||= File.read(Rails.root.join("LICENSE")).freeze
  end

  def self.isolate_version
    @isolate_version ||= `isolate --version 2>/dev/null`.freeze
  rescue Errno::ENOENT
    @isolate_version ||= "".freeze
  end
end
