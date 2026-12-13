# Hermes monitor feed

A read-only JSON feed for the native Vorssaint client. It runs on the Hermes Linux host, uses only the Python 3 standard library, and listens on `127.0.0.1:18764`.

## Run

Run as the Hermes gateway user so the feed can read that user's `state.db` and query the private control socket. Use a private Tailscale Serve route, not Funnel. Replace the sample login with the exact identity forwarded by Serve:

```sh
python3 monitor_feed.py --tailscale-login 'owner@example.invalid'
```

The feed accepts exactly one matching `Tailscale-User-Login` header. Missing, mismatched and duplicate values return `403`. This relies on Serve removing client-supplied identity headers and setting its own. Also restrict access in the tailnet policy. A process on the Linux host can connect directly to loopback and supply its own header, so this check does not authenticate local processes. Do not put an untrusted reverse proxy in front of this port.

For a local test without Serve, start it with `--allow-unauthenticated-local` instead. Startup requires one of these two modes.

The default profile directory is `$HERMES_HOME` or `~/.hermes`. Use `--hermes-home` to choose another profile. The feed reads one profile database. If that profile is served by a shared gateway, or Hermes uses an alternate socket path, pass the actual socket with `--gateway-socket`. The gateway must run as the feed's user. No credentials or Hermes configuration changes are required.

## Snapshot endpoint

`GET /v1/snapshot` returns JSON with `version: 1`, `generated_at` (whole Unix seconds), `history_partial` (boolean) and `sessions`. Each session has `id`, `title`, `model`, `started_at`, `updated_at`, `status`, `input_tokens`, `output_tokens`, `cache_read_tokens`, `cache_write_tokens`, `cost_usd` and `parent_id`. Running and waiting rows also include `turn_started_at` in Unix seconds when the gateway provides elapsed time. The response is marked `Cache-Control: no-store`. An unavailable, malformed or timed-out gateway reply or a database read failure returns `503`.

Live rows come first, followed by history for the past 31 days by `updated_at`. The response is capped at 4,000 sessions total and 4 MiB. Use `--history-limit` (0–4,000) or `--history-hours` (1–744) to narrow history. `history_partial` is `true` when the configured window is shorter than 31 days or a row or byte limit leaves out rows, and `false` otherwise. A linked parent can be outside the snapshot. Hidden rows are omitted. `updated_at` is the latest persisted start, activity or end time, so it need not tick on every poll.

Titles are labels such as “Subagent”, not saved titles that may quote messages. IDs in the observed Hermes formats are preserved. Other IDs are represented by stable opaque digests, including in `parent_id`. The feed does not read message bodies or credential files. It extracts only session identifiers from routing and subagent documents and never emits raw gateway responses.

Token counters come from the session row and can lag in-flight work. The client attributes the entire cumulative session total to `updated_at`, rather than the date of each API call. Cost uses recorded actual cost when available. For parents that may include a child rollup, the feed uses only their direct per-model ledger entries as fallback, or `null` without direct priced entries. Other rows use the recorded estimate or included cost when available.

## Live coverage

- `running`: an in-flight chat, managed worker or session named by the gateway's live `active-work` reply and matched to a stored session, or a subagent with a running ledger entry, a live matching owner process and an unexpired turn lease in the same PID namespace.
- `waiting`: the gateway explicitly reports that the matched turn is waiting for input, such as a tool approval or a clarification.
- `completed`: the stored session has ended. This does not imply the run succeeded.
- `idle`: the session is still open, but the feed has no current evidence that it is running or waiting. A recent timestamp is never enough.

A delegation entry names its parent, which may be idle, so the feed never uses it to mark a parent running. Count-only or unlinked API work, cron, side tasks, startup work not yet in SQLite and ambiguous routes may be absent from the live rows. Separate CLI activity is not a gateway live signal.

This adapter uses the installed Hermes control protocol and SQLite schema. Check it after Hermes upgrades:

```sh
python3 -m unittest -v
```
