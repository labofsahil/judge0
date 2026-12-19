## Workers [/workers]
### Workers [GET]
For each queue you will get:
- `queue` name
- queue `size`, i.e. number of submissions that are currently waiting to be processed
- `available` number of idle threads on active (non-stopping) workers able to accept new jobs
- `idle` number of idle threads on active (non-stopping) workers
- `working` number of busy threads across all subscribed workers (including stopping workers finishing active jobs)
- `paused` always `0` (kept for API compatibility; Sidekiq has no pause state distinct from quiet/stopping)
- `stopping` number of unallocated threads on quiet/stopping workers (`Process#stopping?` covers both `TSTP`/quiet and `TERM` shutdown)

Note: `available`, `idle`, `working`, and `stopping` count **threads**, not worker processes.

+ Response 200 (application/json)
    [
        {
            "queue": "default",
            "size": 0,
            "available": 4,
            "idle": 4,
            "working": 0,
            "paused": 0,
            "stopping": 0
        }
    ]
