#!/usr/bin/env bash
# Calls the GitHub API for the release workflows, as GITHUB_TOKEN.
#   open-pr VERSION     opens the release/VERSION pull request into main, unless one is open
#   merged-branch SHA   prints the head branch of the pull request merged as SHA
#   tag VERSION SHA     tags SHA as vVERSION
set -euo pipefail

fail() {
  echo "::error::$1" >&2
  exit 1
}

usage="Usage: github-api.sh open-pr VERSION | merged-branch SHA | tag VERSION SHA"
[[ ${1:-} =~ ^(open-pr|merged-branch|tag)$ ]] || fail "$usage"
[[ -n ${GITHUB_TOKEN:-} ]] || fail "GITHUB_TOKEN is not set. Pass secrets.GITHUB_TOKEN to the step."
[[ -n ${GITHUB_REPOSITORY:-} ]] || fail "GITHUB_REPOSITORY is not set. Run inside GitHub Actions."

api=${GITHUB_API_URL:-https://api.github.com}
server=${GITHUB_SERVER_URL:-https://github.com}
repo=$GITHUB_REPOSITORY
owner=${repo%%/*}
semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
body_file="$(mktemp)"
trap 'rm -f "$body_file"' EXIT

# call METHOD PATH [JSON]: leaves the response body in $body_file and its HTTP status in $status.
call() {
  local args=(-sS -o "$body_file" -w '%{http_code}' -X "$1" -H "Authorization: Bearer $GITHUB_TOKEN"
    -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28')
  [[ $# -lt 3 ]] || args+=(-H 'Content-Type: application/json' -d "$3")
  status="$(curl "${args[@]}" "$api$2")" || fail "Could not reach the GitHub API at $api."
}

# field EXPRESSION: evaluates a Python expression on `d`, the last response body.
field() {
  python3 -c 'import json, sys
d = json.load(open(sys.argv[1]))
print(eval(sys.argv[2]))' "$body_file" "$1"
}

message() {
  field 'd.get("message", "no message")' 2>/dev/null || echo "HTTP $status"
}

open_pr() {
  local version=$1 branch="release/$1" payload number url
  [[ $version =~ $semver ]] || fail "Version '$version' is not MAJOR.MINOR.PATCH, such as 0.1.0."

  call GET "/repos/$repo/pulls?state=open&base=main&head=$owner:$branch"
  [[ $status == 200 ]] || fail "GitHub refused to list pull requests: $(message)."
  if [[ $(field 'len(d)') -gt 0 ]]; then
    echo "The pull request for $branch is already open: $(field 'd[0]["html_url"]')"
    return
  fi

  payload="$(python3 -c 'import json, sys
version, branch, run = sys.argv[1:]
tick = chr(96)  # a Markdown code span, spelled without literal backticks
print(json.dumps({
    "title": f"chore(release): {version}",
    "head": branch,
    "base": "main",
    "body": f"Release {version}, from {tick}{branch}{tick} into {tick}main{tick}. Merging it "
            f"releases {version} to production: as a canary when a stable track is running, "
            f"or as the only track when none is. Once it reaches production, the merge commit "
            f"is tagged {tick}v{version}{tick}.\n\nOpened by the [release workflow]({run}).",
}))' "$version" "$branch" "${RUN_URL:-$server/$repo/actions}")"
  call POST "/repos/$repo/pulls" "$payload"
  if [[ $status == 403 ]] && grep -qi 'not permitted to create or approve pull requests' "$body_file"; then
    fail "GitHub Actions may not open pull requests here. Turn on \"Allow GitHub Actions to create and approve pull requests\" in Settings, Actions, General, or open it yourself: $server/$repo/compare/main...$branch"
  fi
  [[ $status == 201 ]] || fail "GitHub refused the pull request for $branch: $(message)."
  number="$(field 'd["number"]')"
  url="$(field 'd["html_url"]')"

  call POST "/repos/$repo/issues/$number/assignees" "{\"assignees\": [\"$owner\"]}"
  [[ $status == 201 ]] || echo "::warning::Could not assign the pull request to $owner: $(message)."
  call POST "/repos/$repo/issues/$number/labels" '{"labels": ["deployment"]}'
  [[ $status == 200 ]] || echo "::warning::Could not label the pull request: $(message)."
  echo "Opened the pull request for $branch: $url"
}

check_sha() {
  [[ $1 =~ ^[0-9a-f]{40}$ ]] || fail "'$1' is not a full commit SHA."
}

merged_branch() {
  local sha=$1 branch
  check_sha "$sha"
  call GET "/repos/$repo/commits/$sha/pulls"
  [[ $status == 200 ]] || fail "GitHub refused to list the pull requests for $sha: $(message)."
  # The commit also belongs to any open pull request that contains it; only the merge counts.
  branch="$(field "next((p['head']['ref'] for p in d if p.get('merge_commit_sha') == '$sha'), '')")"
  [[ -n $branch ]] || fail "No pull request was merged as $sha, so it is not a release."
  echo "$branch"
}

tag_release() {
  local version=$1 sha=$2
  [[ $version =~ $semver ]] || fail "Version '$version' is not MAJOR.MINOR.PATCH, such as 0.1.0."
  check_sha "$sha"
  call POST "/repos/$repo/git/refs" "{\"ref\": \"refs/tags/v$version\", \"sha\": \"$sha\"}"
  if [[ $status == 422 ]] && grep -q 'Reference already exists' "$body_file"; then
    fail "v$version already exists. A version is never reused, so release the next one."
  fi
  [[ $status == 201 ]] || fail "GitHub refused the tag v$version: $(message)."
  echo "Tagged $sha as v$version."
}

case $1 in
  open-pr) open_pr "${2:-}" ;;
  merged-branch) merged_branch "${2:-}" ;;
  tag) tag_release "${2:-}" "${3:-}" ;;
esac
