# AGENTS.md

Judge0 is an API-only online code execution system running on **Ruby 3.4.13** (`+YJIT +PRISM`), **Rails 8.1.4.1**, **Puma 8.2.0**, **Sidekiq 8.1.8**, **PostgreSQL 16**, **Redis 7**, **Blueprinter + Oj**, and the [`isolate`](https://raw.githubusercontent.com/ioi/isolate/master/isolate.1.txt) Linux sandbox.

## Architecture & Request Flow

- **API server (`./scripts/server`):** Runs `bundle exec puma -C config/puma.rb` (avoids `rails s` triggering Puma's `clear_binds!` when `-b`/`PORT` is set), so Puma keeps its explicit `tcp://0.0.0.0:<port>?backlog=2048&low_latency=true` bind (avoids Puma 8's IPv6-only `::` default). Cluster mode (`workers`, `preload_app!`, `before_fork` DB disconnect) enables only when `RAILS_SERVER_PROCESSES > 1`.
- **Background worker (`./scripts/workers`):** Sidekiq consumes `--queue ${QUEUE,,}` (lowercased `JUDGE0_VERSION`) and `--queue default`. Exports `DB_POOL="${DB_POOL:-$COUNT}"` so worker DB connections match concurrency.
- **Redis DB split:** DB `0` is Sidekiq (`config/initializers/sidekiq.rb`), DB `1` is `Rails.cache` (`config/environments/production.rb`).
- **Execution pipeline:**
  1. `SubmissionsController#create` / `#batch_create` validates limits/language, checks `Sidekiq::Queue.new(IsolateJob.queue_name).size`, writes the submission already in the queued state (`mark_queued_attributes!`), and enqueues `IsolateJob` (`ActiveJob.perform_all_later` for batches).
  2. For `?wait=true`, `IsolateRunner.perform_now(submission, enqueue: false)` polls `status_id` with adaptive backoff (`0.05s` → `1.0s` cap, `600s` max) inside `Submission.uncached`.
  3. `IsolateJob#perform` runs `initialize_workdir` → `compile` → `run` → `verify` → `cleanup` in `isolate`, persists results with `update_columns`, averages `time`/`memory` across completed runs (returns early on compile failure and breaks after the first non-accepted result), and PUTs Base64 default fields to `callback_url` in `ensure`.

## Key Files

| Area | Files |
|---|---|
| Routes | `config/routes.rb` |
| Auth & gates | `app/controllers/sessions_controller.rb` (inherited by `ApplicationController`, not `HomeController`) |
| Controllers | `app/controllers/{submissions,languages,statuses,info,health,home}_controller.rb` |
| Models & enum | `app/models/{submission,language}.rb`, `app/enumerations/status.rb` (in-memory frozen class, IDs `1..14`, not a DB table) |
| Serialization | `app/blueprints/{submission,language,status}_blueprint.rb`, `app/services/fields/submission.rb` |
| Caching | `app/services/json_cache.rb` (5s L1 monotonic TTL + Redis L2 pre-serialized JSON) |
| Execution | `app/helpers/isolate_runner.rb`, `app/jobs/isolate_job.rb` |
| Config & runtime | `judge0.conf`, `scripts/load-config`, `app/helpers/config.rb`, `config/{puma,database}.yml` / `.rb`, `config/initializers/{oj,sidekiq}.rb` |
| Schema & seeds | `db/schema.rb`, `db/seeds.rb`, `db/languages/{active,archived}.rb` |
| Ops & cron | `scripts/{server,workers}`, `docker-entrypoint.sh`, `Dockerfile`, `cron/{clear_cache,telemetry}`, `lib/tasks/{clear_cache,run_submissions_in_queue}.rake` |
| Tests & bench | `spec/`, `bench/REPORT.md` |

## Commands

This repo has no local Ruby/Postgres/Redis required on the host when running via Docker or a remote sandbox (e.g. ComputeSDK).

```bash
# Development stack (privileged required for isolate)
docker compose -f docker-compose.dev.yml up -d
./scripts/dev/shell

# Setup & tests (with Postgres 16 + Redis 7 running)
bundle install
RAILS_ENV=test bundle exec rails db:create db:migrate db:seed
RAILS_ENV=test bundle exec rspec

# Production server & workers
source ./scripts/load-config
RAILS_ENV=production RUBY_YJIT_ENABLE=1 bundle exec puma -C config/puma.rb
./scripts/workers

# Maintenance
bundle exec rake judge0:clear_cache
bundle exec rake judge0:run_in_queue        # or pass `now`
```

## Non-Obvious Invariants & Gotchas

- **Base64 storage & wire format:** `Submission` stores `source_code`, `stdin`, `stdout`, `expected_output`, `stderr`, and `compile_output` Base64-encoded (`Base64.encode64`, which includes `\n` every 60 bytes — keep this exact format for API compatibility). `message` is stored plain in DB and Base64-encoded on output only when `base64_encoded: true`. `additional_files` is stored raw as `bytea`.
- **Language ordering:** `GET /languages` intentionally returns active languages sorted alphabetically by `name` (via `Language.default_scope`, documented in `docs/api/statuses_and_languages/get_languages.md`). Do **not** switch it to `reorder(:id)`.
- **Multi-file projects:** `Language#is_project` is `name == "Multi-file program"` (ID `89`). Projects forbid `source_code` and require `additional_files`.
- **Ruby 2.7.0 in `Dockerfile`:** `judge0/compilers:1.4.0` is EOL Debian 10 (Buster) and ships `/usr/local/ruby-2.7.0` for user submissions targeting language ID `72`. Do not overwrite it — Judge0 itself runs from `/usr/local/ruby-3.4.13`.
- **Static config & caches:** `Config::*` constants load once at boot from env vars. Changing `judge0.conf` requires restart. Clear `Language.clear_cache!`, `JsonCache.clear_l1!`, and `Rails.cache` in tests (`spec/support/database_cleaner.rb`) and seed/clear tasks.
- **`Oj` `:rails` mode quirks:** `WillPaginate::PageNumber` serializes as a string (`"1"`) unless coerced with `.to_i` (`ApplicationController#pagination_dict`).
- **`IsolateRunner.perform_now` must use `Submission.uncached`:** Otherwise Rails' per-request `QueryCache` pins `status_id = 1` on the first poll and hangs until `MAX_WAIT_TIME_S` (`600s`).
- **`Sidekiq::ProcessSet` quirks:** `p["busy"]` is an integer count of busy threads (never test `!p["busy"]`, since `0` is truthy in Ruby). Materialize `ProcessSet.new.to_a` once before looping over queues (`HealthController#workers`).
- **Queue name fallback:** `IsolateJob::QUEUE_NAME` uses `ENV["JUDGE0_VERSION"].presence || "default"` so empty strings do not produce queue `""`.
- **Cache key namespacing:** Always namespace submission cache keys as `"submission/#{token}"` so arbitrary tokens cannot collide with keys like `"statistics"` or `"judge0/languages/index"`.
- **Secrets in `/api/environment`:** Root-run cron jobs (`cron/clear_cache`, `cron/telemetry`) source `/api/environment`. `scripts/workers` writes it atomically as `0600` (`umask 077` + `mktemp` + `chmod 0600` + `mv -f`). Note `scripts/server` still uses `export | sudo tee /api/environment`.
- **Auth model:** Only `GET /submissions`, `DELETE /submissions/:token`, and `POST /authorize` enforce `authorize_request` (`AUTHZ_TOKEN`). Auth reads `ENV` directly (`config/secrets.yml` was removed for Rails 8).
- **DB concurrency defaults:** `config/puma.rb` and `config/database.yml` both default to `Etc.nprocessors` threads (`2` Puma processes), treating empty/whitespace env values as unset. Keep `DB_POOL >= RAILS_MAX_THREADS` on Puma and `DB_POOL >= COUNT` on Sidekiq.
- **Unprivileged sandboxes & `isolate`:** `isolate --init` requires `/etc/subuid` and privileged namespaces/cgroups; in unprivileged sandboxes it fails cleanly and records `Status.boxerr` (`13`). Mock `isolate` in unit tests (`spec/jobs/isolate_job_spec.rb`).
- **Do not commit `dump.rdb`** (gitignored). Do not drop the unused legacy `clients` table or rewrite historical migrations without explicit approval.
- **No unused railties:** `ActionCable`, `ActionMailer`, `ActiveStorage`, `ActionMailbox`, and `ActionText` are intentionally excluded in `config/application.rb`. Keep `Gemfile` `base64` explicit for Ruby 3.4+.
- **Shell & SQL safety:** Use `Shellwords.escape` on file paths in `IsolateJob`, keep shell metacharacter stripping for `compiler_options` / `command_line_arguments`, use `sub("%s", ...)` instead of `%` formatting, and use `current_database()` instead of interpolating `ENV["POSTGRES_DB"]` in SQL.
- **Gemfile groups:** Keep test-only gems (`database_cleaner-active_record`, `shoulda-matchers`) in `group :test`. Keep `Gemfile.lock` multi-platform (`ruby`, `x86_64-linux`, `aarch64-linux`).
