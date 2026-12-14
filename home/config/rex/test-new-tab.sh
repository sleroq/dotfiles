#!/usr/bin/env bash
set -euo pipefail

session=$(rex session new --shell=none -- /bin/sleep 60)
trap 'rex session kill "$session"' EXIT
rex window new -s "$session" --shell=none -- /bin/sleep 60 >/dev/null
rex window new -s "$session" --focus=false --shell=none -- /bin/sleep 60 >/dev/null

# Simulate the client processing New Tab both immediately and after a delay.
for delay in 0 0.3; do
  before=$(rex session inspect "$session" --json | jq -c '[.windows[].window_id]')
  rex api call -s "$session" client.action '{"action":"new_tab_after_current","origin":"key"}' |
    jq -e '.client_actions == [{action: "client.tab.new"}]' >/dev/null
  sleep "$delay"
  added=$(rex window new -s "$session" --json --shell=none -- /bin/sleep 60 | jq -r '.window_id')

  for _ in {1..60}; do
    if rex session inspect "$session" --json | jq -e --argjson before "$before" --arg added "$added" '
      .active_window_id == $added and
      [.windows[].window_id] == ($before[:-1] + [$added, $before[-1]])
    ' >/dev/null; then
      continue 2
    fi
    sleep 0.05
  done
  echo "New tab not focused immediately after the source (delay: $delay)" >&2
  exit 1
done
