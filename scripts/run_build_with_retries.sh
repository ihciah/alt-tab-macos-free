#!/usr/bin/env bash
# Retry only the hosted runner-acquisition timeout, using a unique child workflow run name.
# Usage: run_build_with_retries.sh <owner/repo> <source-revision> <tooling-branch-or-tag> <version> <release-boolean>
set -euo pipefail

repo="$1"
source_revision="$2"
tooling_ref="$3"
version="$4"
release="$5"
: "${DISPATCH_TOKEN:?Set a unique per-controller DISPATCH_TOKEN}"
: "${GH_TOKEN:?GitHub Actions authentication is required}"
case "$DISPATCH_TOKEN" in
  *[!A-Za-z0-9._-]*) echo "DISPATCH_TOKEN contains unsupported characters" >&2; exit 1 ;;
esac
max_attempts="${MAX_RUNNER_ATTEMPTS:-12}"
case "$max_attempts" in
  ''|*[!0-9]*|0) echo "MAX_RUNNER_ATTEMPTS must be a positive integer" >&2; exit 1 ;;
esac
case "$release" in
  true|false) ;;
  *) echo "release must be true or false" >&2; exit 1 ;;
esac

command -v gh >/dev/null
run_title="arm64-release-dispatch-$DISPATCH_TOKEN"
child_run_id=""
watch_pid=""

find_child_run() {
  gh run list --workflow build-worker.yml --event workflow_dispatch --repo "$repo" \
    --limit 20 --json databaseId,displayTitle \
    --jq ".[] | select(.displayTitle == \"$run_title\") | .databaseId"
}

cancel_child() {
  trap '' INT TERM
  printf 'Controller interrupted; cancelling exactly %s\n' "$run_title" >&2
  if [ -n "$watch_pid" ]; then
    kill "$watch_pid" 2>/dev/null || true
    wait "$watch_pid" 2>/dev/null || true
    watch_pid=""
  fi
  # Also cover interruption between dispatch and run discovery.
  for _ in $(seq 1 5); do
    child_run_id="$(find_child_run 2>/dev/null || true)"
    if [ -n "$child_run_id" ]; then
      gh run cancel "$child_run_id" --repo "$repo" || true
      break
    fi
    /bin/sleep 2
  done
  exit 143
}
trap cancel_child INT TERM

gh workflow run build-worker.yml --ref "$tooling_ref" --repo "$repo" \
  -f "version=$version" -f "release=$release" -f "source=$source_revision" \
  -f "dispatch_token=$DISPATCH_TOKEN"

for _ in $(seq 1 10); do
  child_run_id="$(find_child_run)"
  [ -n "$child_run_id" ] && break
  /bin/sleep 6
done
[ -n "$child_run_id" ] || { echo "could not find uniquely named child run: $run_title" >&2; exit 1; }
gh run view "$child_run_id" --repo "$repo" --json url --jq .url

for attempt in $(seq 1 "$max_attempts"); do
  printf '\nBuild attempt %s/%s\n' "$attempt" "$max_attempts"
  if [ "$attempt" -gt 1 ]; then
    # Safe only after proving no runner was acquired and no child step ran.
    gh run rerun "$child_run_id" --repo "$repo"
    /bin/sleep 5
  fi
  set +e
  gh run watch "$child_run_id" --repo "$repo" --exit-status --interval 30 &
  watch_pid=$!
  wait "$watch_pid"
  watch_status=$?
  set -e
  watch_pid=""
  if [ "$watch_status" -eq 0 ]; then
    printf 'Build completed successfully on attempt %s\n' "$attempt"
    exit 0
  fi

  runner="$(gh api "repos/$repo/actions/runs/$child_run_id/jobs" --jq '.jobs[0].runner_name // ""')"
  if [ -n "$runner" ]; then
    printf 'Child failed or was cancelled while running on %s; refusing to retry it.\n' "$runner" >&2
    gh run view "$child_run_id" --repo "$repo" --log-failed
    exit 1
  fi
  job_id="$(gh api "repos/$repo/actions/runs/$child_run_id/jobs" --jq '.jobs[0].id')"
  annotations="$(gh api "repos/$repo/check-runs/$job_id/annotations" --jq '.[].message')"
  case "$annotations" in
    *'The job was not acquired by Runner of type hosted'*)
      printf 'Runner capacity was unavailable; no build steps ran.\n'
      ;;
    *)
      printf 'Unrecognized cancellation; refusing to retry it: %s\n' "$annotations" >&2
      exit 1
      ;;
  esac
done

printf 'Runner was not acquired after %s attempts.\n' "$max_attempts" >&2
exit 1
