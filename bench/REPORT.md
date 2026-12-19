# judge0 Audit, Modernization & Performance Report

Benchmarked in production mode inside a **ComputeSDK** sandbox (`managed/promigence`, `medium`: 2 vCPU, 4 GB RAM, Debian 12 bookworm, Ruby `3.4.13` with `+YJIT +PRISM`, PostgreSQL `16.16`, Redis `7.0.15`, `wrk 4.1.0`).

Load profile: `2s` warmup, then `wrk -t4 -c64 -d15s --latency` against `http://127.0.0.1:2358` with `RAILS_ENV=production`, `RUBY_YJIT_ENABLE=1`, `RAILS_MAX_THREADS=8`, `AUTHZ_TOKEN=bench-authz`, `AUTHZ_HEADER=X-Auth-User`, `MAX_QUEUE_SIZE=100000`, 47 seeded languages, and 50 seeded completed submissions (`id=1..50`). Every single benchmark reported **0 non-2xx responses**.

Exact benchmark commands (run once with `RAILS_SERVER_PROCESSES=1` for the 1-worker apples-to-apples table, and once with `RAILS_SERVER_PROCESSES=2` for the 2-worker scaling table, with `RAILS_ENV=production RUBY_YJIT_ENABLE=1 RAILS_MAX_THREADS=8 PORT=2358 AUTHZ_TOKEN=bench-authz AUTHZ_HEADER=X-Auth-User MAX_QUEUE_SIZE=100000`):

```bash
# Public GET endpoints (each preceded by a 2s warmup)
wrk -t4 -c64 -d15s --latency http://127.0.0.1:2358/languages
wrk -t4 -c64 -d15s --latency http://127.0.0.1:2358/languages/72
wrk -t4 -c64 -d15s --latency http://127.0.0.1:2358/statuses
wrk -t4 -c64 -d15s --latency "http://127.0.0.1:2358/submissions/${TOKEN}"
wrk -t4 -c64 -d15s --latency "http://127.0.0.1:2358/submissions/batch?tokens=${BATCH_TOKENS}"
wrk -t4 -c64 -d15s --latency http://127.0.0.1:2358/statistics

# Authorized GET /submissions
wrk -t4 -c64 -d15s --latency -H "X-Auth-User: bench-authz" http://127.0.0.1:2358/submissions

# POST /submissions (Sidekiq stopped so we measure pure HTTP + Postgres + Redis-enqueue;
# verified 0 non-2xx responses and LLEN queue:default == inserted rows with id > 50)
wrk -t4 -c64 -d15s --latency -s bench/post-submission.lua http://127.0.0.1:2358/submissions
```

`bench/post-submission.lua` sends `POST` with `Content-Type: application/json` and body (using string `"true"` for `base64_encoded` so it also works when `DISABLE_IMPLICIT_BASE64_ENCODING=true`):

```json
{"source_code":"cHV0cyAx","language_id":72,"stdin":"","expected_output":"MQ==","base64_encoded":"true"}
```

> **Note on prior `bench/` numbers:** The previous `bench/after-post-submissions.txt` targeted port `3000` (development mode) and returned `50/50` non-2xx responses (~242 KB error pages). Those invalid results have been replaced with clean production-mode measurements below.

> **Caveat on `bench/baseline-get-submissions.txt` `wrk` stats:** The baseline file is a single raw `wrk` capture (`6439 / 15.02s = 428.70 req/s`, matching `Requests/sec: 428.75`). Under severe single-worker contention (`50% = 29.06ms`, `75% = 727.94ms`, `90% = 1.15s`), `wrk 4.1.0`'s `Thread Stats` (`Avg Req/Sec 237.47` × 4 ≈ `950` and `Avg Latency 371.74ms` vs Little's Law `64 / 428.75 = 149ms`) diverge because bimodal stall intervals skew per-tick non-zero `Req/Sec` sampling and mean latency. (The smoother post-change run reconciles cleanly: `64 / 71.55ms = 894` and `4 × 224.07 = 896` vs `892.08 req/s`.) The sandbox has been destroyed, so this baseline was not re-run.

## 1-Worker Apples-to-Apples (`RAILS_SERVER_PROCESSES=1`)

| Endpoint | Baseline req/s | After req/s | Gain | Baseline p99 | After p99 | p99 Reduction |
|---|---:|---:|---:|---:|---:|---:|
| `GET /languages` | 1,596.26 | **3,032.14** | **+90% (1.90×)** | 362.73ms | **23.14ms** | **-93.6% (15.7×)** |
| `GET /languages/72` | 1,105.31 | **2,984.15** | **+170% (2.70×)** | 638.36ms | **23.47ms** | **-96.3% (27.2×)** |
| `GET /statuses` | 1,604.66 | **3,024.52** | **+88% (1.88×)** | 390.35ms | **23.27ms** | **-94.0% (16.8×)** |
| `GET /submissions` (authz) | 428.75 | **892.08** | **+108% (2.08×)** | 1,350.00ms | **116.15ms** | **-91.4% (11.6×)** |
| `GET /submissions/:token` | 1,261.48 | **2,006.78** | **+59% (1.59×)** | 455.53ms | **35.47ms** | **-92.2% (12.8×)** |
| `GET /submissions/batch` (10) | 711.98 | **1,412.65** | **+98% (1.98×)** | 808.65ms | **50.13ms** | **-93.8% (16.1×)** |
| `GET /statistics` (L1 cache) | 1,469.28 | **3,011.08** | **+105% (2.05×)** | 393.19ms | **23.21ms** | **-94.1% (16.9×)** |
| `POST /submissions` | 398.87 | **1,026.46** | **+157% (2.57×)** | 1,440.00ms | **71.05ms** | **-95.1% (20.3×)** |

*(Before adding the 5s L1 cache to `GET /statistics`, Redis-only pre-serialized JSON achieved `2,396.01 req/s`, `29.78ms` p99. `GET /languages` single-mode sanity run after removing the 1-worker cluster warning: `2,980.60 req/s`, `23.73ms` p99.)*

## 2-Worker Scaling (`RAILS_SERVER_PROCESSES=2`, matching `nproc=2` & Judge0 default)

These runs reflect the **combined** effect of the code changes and doubling Puma workers from `1` to `2` (no 2-worker run of the baseline code was captured, and raw 2-worker `wrk` logs were not committed separately).

| Endpoint | 2-Worker req/s | vs 1w After | vs 1w Baseline (combined) | 2-Worker p99 | Avg Latency |
|---|---:|---:|---:|---:|---:|
| `GET /languages` | **8,785.03** | **2.90×** | **5.50×** | **11.40ms** | 7.29ms |
| `GET /statuses` | **8,788.60** | **2.91×** | **5.48×** | **10.57ms** | 7.28ms |
| `GET /statistics` | **7,958.67** | **2.64×** | **5.42×** | **12.58ms** | 8.06ms |
| `GET /submissions/:token` | **4,964.55** | **2.47×** | **3.94×** | **18.52ms** | 12.88ms |
| `GET /submissions/batch` (10) | **3,067.03** | **2.17×** | **4.31×** | **26.70ms** | 20.86ms |
| `GET /submissions` (authz) | **1,980.35** | **2.22×** | **4.62×** | **74.05ms** | 32.47ms |
| `POST /submissions` | **1,615.92** | **1.57×** | **4.05×** | **55.40ms** | 39.57ms |

*(Why cached GETs show >2× over 1w after: with 1 Puma process serving 64 keep-alive connections, single-process GVL/scheduler queuing capped throughput near ~3,030 req/s / ~21ms avg latency; adding a second process on the second vCPU relieved that queue and cut avg latency to ~7.3ms. In both 1-worker and 2-worker `POST /submissions` tests, Sidekiq `LLEN queue:default` matched inserted Postgres rows 1:1 — `17,495` and `26,957` respectively — confirming real DB persistence and Sidekiq enqueueing.)*

## `POST /submissions?wait=true` Failure-Path Latency (Sidekiq Running, `isolate` Unavailable)

Because `isolate --init` fails in the unprivileged ComputeSDK sandbox (`User isolate not found in /etc/subuid`), every job exits early with `Status.boxerr` (`13`). These measurements capture **polling/enqueue/failure-path latency only** — they do **not** represent real compilation or execution time:

- **Baseline (`68be740`)**: `2.010739s` (mandatory `2.0s` initial sleep)
- **After (`Submission.uncached` + adaptive `50ms` initial poll)**:
  - Run #1 (Sidekiq job finished at `65.06ms`, after first `50ms` poll): `0.194787s`
  - Run #2 (Sidekiq job finished at `7.98ms`): `0.063706s`
  - Run #3 (Sidekiq job finished at `13.94ms`): `0.068079s`

## Summary of Changes

1. **Stack upgrade (Ruby `3.4.13` native, zero `RUBYOPT` shims)**:
   - `rails` `6.1.7.7` → `8.1.4.1`, `puma` `5.6.8` → `8.2.0`, `sidekiq` `7.3.10` → `8.1.8`, `pg` `1.3.5` → `1.7.1`, `redis` `4.8.1` → `5.4.1`, `rack-cors` `1.1.1` → `3.0.0`, `httparty` `0.21.0` → `0.25.1`, `will_paginate` `3.3.1` → `4.0.1`, `rspec-rails` `6.1.5` → `8.1.0`, `shoulda-matchers` `5.3.0` → `8.0.1`, `listen` `3.7.1` → `3.10.1`.
   - Removed EOL/unused gems & boilerplate: `active_model_serializers`, `enumerations`, `annotate`, `config/secrets.yml`, `config/initializers/new_framework_defaults.rb`, unused `ActionCable`/`ActionMailer` railties & files, `dump.rdb`, and stale Resque leftovers.
   - Added explicit `base64` gem; updated `Dockerfile` bundler `2.1.4` → `2.6.7`.
2. **Serialization & Caching**:
   - Replaced `ActiveModelSerializers` with `Blueprinter` + `Oj` (`SubmissionBlueprint`, `LanguageBlueprint`, `StatusBlueprint`).
   - Added `JsonCache` (5s L1 monotonic TTL + Redis L2 pre-serialized JSON) for `/languages`, `/languages/all`, `/languages/:id`, and `/statistics`.
   - Pre-serialized immutable `/statuses` JSON once at boot.
   - Namespaced submission cache key (`"submission/#{token}"`), cached raw attribute hashes instead of `ActiveRecord::Base` Marshal blobs, and invalidated cache on `DELETE /submissions/:token`.
3. **Database & Models**:
   - Added migration `20261218193500_add_performance_indexes_to_submissions.rb`: `created_at DESC`, `status_id`, and unique `token` index.
   - Replaced `Enumerations::Base` with frozen zero-dep `Status` class (`BY_ID` O(1) lookup).
   - Added `Language.cached_map` / `cached_find` (immutable `CachedLanguage` structs) eliminating N+1 lookups on `GET /submissions`, `GET /submissions/batch`, and `Submission` validations.
   - Single-INSERT queued submission creation (`mark_queued_attributes!`), dropped `exists?(token:)` SELECT loop in favor of unique index + `RecordNotUnique` retry, used `ActiveJob.perform_all_later` for `POST /submissions/batch`.
   - Fixed `config/database.yml` pool sizing to per-process `DB_POOL` / `RAILS_MAX_THREADS` and exported `DB_POOL="$COUNT"` in `scripts/workers`.
   - Column projection (`SELECT` only requested DB columns) on `GET /submissions` and `GET /submissions/batch`.
4. **Bugs, Security & Sandbox Fixes**:
   - Fixed `Dir.exists?` → `Dir.exist?` crash on Ruby 3.4 in `IsolateJob`.
   - Fixed `HealthController#workers` integer `busy` thread bug (was `available: 0, idle: 0, working: 1` when idle; now `available: 4, idle: 4, working: 0`).
   - Fixed `IsolateRunner.perform_now` `QueryCache` hang (`Submission.uncached`) and replaced 2s initial sleep with adaptive 50ms backoff.
   - Fixed `InfoController#statistics` SQL interpolation (`current_database()`), stale `@@language_name`, index-friendly date range, redundant `COUNT(*)`, nil status guard, and lazy `isolate --version` load.
   - Fixed `SubmissionsController#index` `per_page <= 0` rejection, `MAX_PER_PAGE` cap (`100`), and explicit integer coercion in `ApplicationController#pagination_dict` (`WillPaginate::PageNumber` under Oj `:rails` mode).
   - Batched `sudo touch`/`chown`/`rm -rf` in `IsolateJob`, switched worker transitions to `update_columns`, guarded `isolate --init` failure and best-effort `cleanup`, replaced `rescue Exception` with `rescue StandardError`, safely escaped shell paths, and logged callback failures.

## Verification

- `bundle exec rspec` (Ruby `3.4.13`, Rails `8.1.4.1`, no `RUBYOPT`): **`35 examples, 0 failures`** (`0.21s`).
- `db:migrate:status`: all 28 migrations `up`.
- Live smoke tests: `/languages`, `/languages/72`, `/statuses`, `/submissions`, `/submissions/:token`, `/submissions/batch`, `/statistics`, `/workers` (`available: 4, idle: 4, working: 0`), `/submissions?per_page=0` (`400`), `POST /submissions?wait=true` (failure path returning `201` with `Status.boxerr` in `0.06s–0.19s`).
- Caveat: the ComputeSDK sandbox lacks `/etc/subuid` mapping for `isolate`, so `isolate --init` cleanly fails and records `Status.boxerr` (`13`). `IsolateJob` control flow (`Dir.exist?`, `compile`, `run`, `verify`, `cleanup`, `update_columns`, callback) is covered by mocked unit specs in `spec/jobs/isolate_job_spec.rb`; real `isolate` execution was not exercised in this environment.
