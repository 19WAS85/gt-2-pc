#!/bin/bash
# Dispatch the release workflow's Windows x64 job on GitHub Actions, wait for it
# and download the release-windows-x64 artifacts (MSI, ZIP and SHA256SUMS).
#
# Usage: scripts/build-windows-ci.sh [--ref <branch|sha>] [--repo <owner>/<repo>] [--out <dir>]
#
# The repository defaults to the `fork` remote when present, since manual runs
# belong there; the upstream repository is often read-only for contributors.
# Artifacts land in dist/ci-windows by default.
set -euo pipefail

gt2_root="$(cd "$(dirname "$0")/.." && pwd)"
gt2_ref="$(git -C "$gt2_root" rev-parse --abbrev-ref HEAD)"
gt2_repo="${GH_REPO:-}"
gt2_out="$gt2_root/dist/ci-windows"

while [ $# -gt 0 ]; do
    case "$1" in
        --ref) gt2_ref="$2"; shift 2 ;;
        --repo) gt2_repo="$2"; shift 2 ;;
        --out) gt2_out="$2"; shift 2 ;;
        -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
    esac
done

[ "$gt2_ref" != "HEAD" ] || { echo 'Detached HEAD; pass --ref <branch>' >&2; exit 2; }
command -v gh >/dev/null 2>&1 || { echo 'GitHub CLI (gh) is required: https://cli.github.com' >&2; exit 1; }
gh auth status --hostname github.com >/dev/null 2>&1 || { echo "Run 'gh auth login' first." >&2; exit 1; }

if [ -z "$gt2_repo" ]; then
    gt2_url="$(git -C "$gt2_root" remote get-url fork 2>/dev/null \
        || git -C "$gt2_root" remote get-url origin)"
    gt2_repo="${gt2_url%.git}"
    gt2_repo="${gt2_repo#*github.com[:/]}"
    case "$gt2_repo" in
        */*) ;;
        *) echo "Cannot derive owner/repo from $gt2_url; pass --repo" >&2; exit 1 ;;
    esac
fi
export GH_REPO="$gt2_repo"

echo "Dispatching Windows x64 build of $gt2_ref on $gt2_repo..."
gt2_previous="$(gh run list --workflow=release.yml --event=workflow_dispatch \
    --limit 1 --json databaseId --jq '.[0].databaseId // 0')"
gh workflow run release.yml --ref "$gt2_ref" -f windows_only=true

gt2_run=""
for _ in $(seq 1 60); do
    sleep 2
    gt2_run="$(gh run list --workflow=release.yml --event=workflow_dispatch \
        --branch "$gt2_ref" --limit 1 --json databaseId --jq '.[0].databaseId // 0' 2>/dev/null)" \
        || gt2_run=""
    [ "$gt2_run" != "$gt2_previous" ] && break
    gt2_run=""
done
[ -n "$gt2_run" ] || { echo 'The workflow run did not appear; check the Actions tab.' >&2; exit 1; }

echo "Watching run $gt2_run..."
# gh run watch aborts the whole build on a transient network error, so poll instead.
gt2_last=""
while :; do
    gt2_state="$(gh run view "$gt2_run" --json status,conclusion \
        --jq '.status + " " + (.conclusion // "")' 2>/dev/null)" || { sleep 15; continue; }
    if [ "$gt2_state" != "$gt2_last" ]; then
        echo "$gt2_state"
        gt2_last="$gt2_state"
    fi
    case "$gt2_state" in
        completed*) break ;;
    esac
    sleep 15
done
if [ "$gt2_state" != "completed success" ]; then
    echo "Run $gt2_run finished: ${gt2_state#completed }" >&2
    exit 1
fi

rm -rf "$gt2_out"
gh run download "$gt2_run" --name release-windows-x64 --dir "$gt2_out"
echo "Windows artifacts downloaded to $gt2_out:"
ls -lh "$gt2_out"
