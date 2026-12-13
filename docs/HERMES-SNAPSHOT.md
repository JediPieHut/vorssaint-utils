# Monitor a remote Hermes gateway

In **Settings → Dynamic Island → AI Agents**, enable AI Agents and turn on **Hermes**. Enter the full HTTPS snapshot URL and select **Save**. Use a private endpoint, such as a Tailscale Serve URL restricted to your tailnet. The app does not accept credentials or query parameters in the URL, send an authorization header, or follow redirects.

The **Now** card shows waiting sessions first and gives grouped running subagents a separate count. Only running sessions animate the closed island. Usage cards show tokens by model and reported costs. When the feed reports incomplete history, the Spending, Trend, Models and Activity cards show **Partial history**. If a poll fails or the snapshot is stale, the app hides the last known running and waiting sessions and keeps the last usage totals and coverage warning until a fresh snapshot arrives. Turning Hermes off or changing the URL clears the old snapshot.

## Set up the Linux host

The Mac needs a snapshot URL, not a Hermes admin token. Run the [read-only adapter](../Tools/HermesMonitor/README.md) as the gateway user. With Tailscale on both machines, use a free HTTPS port on the Linux host:

```sh
tailscale serve --bg --https=18764 http://127.0.0.1:18764
```

Append `/v1/snapshot` to the HTTPS address that Serve prints. Open that URL on the Mac to check that it returns JSON before saving it in Settings. A 403 means the forwarded login did not match. To remove this route, run `tailscale serve --https=18764 off` on the host.

The host feed returns live work first, followed by session history from the last 31 days by default. The feed caps the response at 4,000 sessions total, and charts only cover the sessions returned. If the gateway is down, the feed returns HTTP `503`. A successful snapshot with no running or waiting sessions means no live work was reported.

## Snapshot format

Serve `200 OK` with JSON, at most 4,256 rows and 4 MiB. Each response replaces the previous snapshot, so include all sessions you want reflected in the usage cards. Use stable, unique session IDs and emit `generated_at` on each snapshot. Dates are Unix seconds, including fractional seconds. Responses more than one minute out of sync with the Mac's clock are not treated as live. The app polls about every five seconds while monitoring runs.

```json
{
  "version": 1,
  "generated_at": 1800000000,
  "history_partial": true,
  "sessions": [
    {
      "id": "example-session",
      "title": "Review the release notes",
      "model": "example-model",
      "started_at": 1799999900,
      "updated_at": 1799999999,
      "turn_started_at": 1799999992.5,
      "status": "running",
      "input_tokens": 240,
      "output_tokens": 42,
      "cache_read_tokens": 130,
      "cache_write_tokens": 0,
      "cost_usd": null,
      "parent_id": null
    }
  ]
}
```

Status is `running`, `waiting`, `idle` or `completed`. Set the optional `history_partial` flag to `true` when the returned history is incomplete. An omitted or false flag does not show the warning. Use the optional `turn_started_at` for the start of the current turn. It cannot precede `started_at` or go past `generated_at`, except within the same second when the host rounds `generated_at` down. Without it, the app shows a dash instead of the age of the session.

Counters are cumulative **for that session only**, with cache traffic separate from `input_tokens`. If a child session has its own row, its usage must not be included in the parent's counters. Use `parent_id` to link a child to its parent, or `null` for a root. A running child counts as grouped work rather than getting a second live row when its parent is also running. `cost_usd: null` means unknown. The app does not estimate it from model prices.

The feed does not carry individual request timestamps. Charts place each session's total at `updated_at`, so resuming a session can move its total to a new day. Hermes contributes no request count, burn rate, plan limits, budget alerts or finish notices. Snapshots stay in memory and do not enter the local usage archive.

## Developer build

On an Apple Silicon Mac with macOS 14 or later and the Xcode Command Line Tools, run:

```sh
./build.sh --test-suite=agents
./build.sh --dev --install
```

The Developer app uses the `com.vorssaint.utils.dev` preference domain. For a prefs-based test, quit the Developer app first. Replace the example URL with your endpoint, then relaunch and enable AI Agents if it is off:

```sh
defaults write com.vorssaint.utils.dev notchAgentsHermesSnapshotURL -string 'https://gateway.example.test/snapshot'
defaults write com.vorssaint.utils.dev notchAgentsHermes -bool true
```

Confirm that a running session appears in **Now** and the same session's totals do not double on the next poll. Stop or disconnect the endpoint: **Now** should report the snapshot as unavailable, without showing the last sessions as live. Reconnect it to check recovery.
