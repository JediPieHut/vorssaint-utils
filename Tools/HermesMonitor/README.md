# Hermes monitor feed

A JSON feed for the native Vorssaint client. The default feed is read-only. It runs on the Hermes Linux host, uses only the Python 3 standard library, and listens on `127.0.0.1:18764`.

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

By default, titles are labels such as “Subagent”. With `--session-titles`, the feed uses the saved conversation title from `state.db`, strips recognised speech tags and system notices, and falls back to a source label when no usable title remains. It adds `project` as a string when it can match a named project in `projects.db`: first by the recorded project ID, then by the closest matching project folder, then through a stored parent. Unmatched projects are omitted. The feed never returns workspace paths. Saved titles can quote private conversation text. Enable the flag only if everyone who can read the snapshot should see those titles and project names.

IDs in the observed Hermes formats are preserved. Other IDs are represented by stable opaque digests, including in `parent_id`. Parent links come from the stored relationship, not from which sessions happen to be active. The snapshot does not query message bodies or read credentials. It extracts only session IDs from routing and subagent documents and never emits raw gateway responses.

Token counters come from the session row and can lag in-flight work. The client attributes the entire cumulative session total to `updated_at`, rather than the date of each API call. Cost uses recorded actual cost when available. For parents that may include a child rollup, the feed uses only their direct per-model ledger entries as fallback, or `null` without direct priced entries. Other rows use the recorded estimate or included cost when available.

## Optional controls

Without `--control-token-file PATH`, both control routes are off. This flag requires `--tailscale-login` and is independent of `--session-titles`. The file must be a regular file owned by the feed user, with mode `0600` and one dedicated, random token written as 64 hexadecimal characters followed by a newline. The feed reads the file at startup. Keep using `/usr/bin/python3 -IB` if the service already uses it.

Send `Authorization: Bearer <token>` on each control request over the same private HTTPS Serve origin as the snapshot. The feed also checks the Tailscale login on each request. Cookies, query parameters, and the Tailscale login alone do not authenticate controls. Do not embed the token in browser code. Cross-origin requests are not supported. For a `POST`, set `Origin` to the exact HTTPS Serve origin, with no path or trailing slash. Serve must pass the original `Host`. For a `GET`, the `Origin` header may be absent, but it must match if supplied.

- `GET /v1/inbox` returns `version: 1`, `requests` and `capabilities`. A request has `session_id`, `request_id`, `kind` (`approval` or `clarify`), `text` and `choices`. An unavailable backend returns `503`, not an empty inbox.
- `POST /v1/respond` accepts an `application/json` body of at most 8 KiB. It takes exactly four string fields: `session_id`, `request_id`, `kind` and `answer`. Use the inbox request ID for `approval` or `clarify`, and `""` for `reply` or `steer`. Approval answers are `once` or `deny`. The feed returns `{"ok":true}` only if the backend advertises the action in `capabilities` and confirms the response.

The current backend can show pending Desktop approvals but advertises no write capabilities. Respond in the attached Hermes Desktop session. Control responses are not cached, and the feed does not log tokens, request contents, or upstream error details.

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

Use a spare loopback listener and synthetic data for control tests, including any token file. For a live title coverage check, use the read-only snapshot and report aggregate counts without printing titles, project names or IDs.
