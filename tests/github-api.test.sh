#!/usr/bin/env bash
# Tests for scripts/release/github-api.sh, against a fake GitHub API.
set -u

root="$(cd "$(dirname "$0")/.." && pwd)"
script="$root/scripts/release/github-api.sh"
work="$(mktemp -d)"
failures=0

fail_case() {
  echo "FAIL $1: $2"
  failures=$((failures + 1))
}

ok() { echo "ok   $1"; }

# The fake API answers each "METHOD /path" from routes.json and records every request.
port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
echo '{}' >"$work/routes.json"
python3 - "$port" "$work" >/dev/null 2>&1 <<'EOF' &
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
port, work = int(sys.argv[1]), sys.argv[2]
class H(BaseHTTPRequestHandler):
    def answer(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length).decode() if length else ""
        with open(f"{work}/requests.jsonl", "a") as f:
            f.write(json.dumps({"method": self.command, "path": self.path, "body": body,
                                "auth": self.headers.get("Authorization", "")}) + "\n")
        routes = json.load(open(f"{work}/routes.json"))
        route = routes.get(f"{self.command} {self.path.split('?')[0]}",
                           {"status": 404, "body": {"message": "Not Found"}})
        reply = json.dumps(route["body"]).encode()
        self.send_response(route["status"])
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(reply)))
        self.end_headers()
        self.wfile.write(reply)
    do_GET = do_POST = answer
    def log_message(self, *a):
        pass
HTTPServer(("127.0.0.1", port), H).serve_forever()
EOF
server=$!
trap '{ kill "$server" && wait "$server"; } 2>/dev/null; rm -rf "$work"' EXIT
for _ in $(seq 1 20); do
  python3 -c "import socket, sys; socket.create_connection(('127.0.0.1', int(sys.argv[1])), 0.2)" "$port" 2>/dev/null && break
  sleep 0.1
done

# routes <json>: the fake API's answers for the next case, which starts with no requests.
routes() {
  printf '%s' "$1" >"$work/routes.tmp" && mv "$work/routes.tmp" "$work/routes.json"
  : >"$work/requests.jsonl"
}

api() {
  env -i PATH="$PATH" GITHUB_API_URL="http://127.0.0.1:$port" GITHUB_SERVER_URL=https://github.example \
    GITHUB_REPOSITORY=octo/coffee GITHUB_TOKEN=not-a-real-token RUN_URL=https://github.example/runs/7 \
    "$script" "$@"
}

# requests <python assertions on `r`, the list of recorded requests>
requests() {
  python3 -c "import json, sys
r = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
$1" "$work/requests.jsonl"
}

none_open='"GET /repos/octo/coffee/pulls": {"status": 200, "body": []}'
created='"POST /repos/octo/coffee/pulls": {"status": 201, "body": {"number": 12, "html_url": "https://github.example/octo/coffee/pull/12"}}'
assigned='"POST /repos/octo/coffee/issues/12/assignees": {"status": 201, "body": {}}'
labelled='"POST /repos/octo/coffee/issues/12/labels": {"status": 200, "body": []}'

routes "{$none_open, $created, $assigned, $labelled}"
if api open-pr 0.1.0 >"$work/out" 2>&1 && grep -q "pull/12" "$work/out" && requests "
assert all(q['auth'] == 'Bearer not-a-real-token' for q in r), r
assert 'head=octo:release/0.1.0' in r[0]['path'] and 'base=main' in r[0]['path'], r[0]
p = json.loads(r[1]['body'])
assert (p['title'], p['head'], p['base']) == ('chore(release): 0.1.0', 'release/0.1.0', 'main'), p
assert 'https://github.example/runs/7' in p['body'], p
assert 'as a canary' in p['body'] and 'as the only track' in p['body'] and 'v0.1.0' in p['body'], p
assert json.loads(r[2]['body']) == {'assignees': ['octo']}, r[2]
assert json.loads(r[3]['body']) == {'labels': ['deployment']}, r[3]"; then
  ok "a release opens its pull request into main, assigned and labelled"
else
  fail_case "a release opens its pull request into main" "$(cat "$work/out")"
fi

routes '{"GET /repos/octo/coffee/pulls": {"status": 200, "body": [{"html_url": "https://github.example/octo/coffee/pull/9"}]}}'
if api open-pr 0.1.0 >"$work/out" 2>&1 && grep -q "already open: https://github.example/octo/coffee/pull/9" "$work/out" &&
  requests "assert [q['method'] for q in r] == ['GET'], r"; then
  ok "an open pull request is reported, not duplicated"
else
  fail_case "an open pull request is reported, not duplicated" "$(cat "$work/out")"
fi

routes "{$none_open, \"POST /repos/octo/coffee/pulls\": {\"status\": 403, \"body\": {\"message\": \"GitHub Actions is not permitted to create or approve pull requests.\"}}}"
if api open-pr 0.1.0 >"$work/out" 2>&1; then
  fail_case "a refused pull request names the setting" "exit 0"
elif grep -q "Allow GitHub Actions to create and approve pull requests" "$work/out" &&
  grep -q "https://github.example/octo/coffee/compare/main...release/0.1.0" "$work/out"; then
  ok "a refused pull request names the setting and the compare link"
else
  fail_case "a refused pull request names the setting" "$(cat "$work/out")"
fi

routes "{$none_open, \"POST /repos/octo/coffee/pulls\": {\"status\": 422, \"body\": {\"message\": \"Validation Failed\"}}}"
if api open-pr 0.1.0 >"$work/out" 2>&1; then
  fail_case "another refusal fails with GitHub's message" "exit 0"
elif grep -q "Validation Failed" "$work/out"; then
  ok "another refusal fails with GitHub's message"
else
  fail_case "another refusal fails with GitHub's message" "$(cat "$work/out")"
fi

routes "{$none_open, $created, \"POST /repos/octo/coffee/issues/12/assignees\": {\"status\": 403, \"body\": {\"message\": \"Forbidden\"}}, $labelled}"
if api open-pr 0.1.0 >"$work/out" 2>&1 && grep -q "::warning::" "$work/out" && grep -q "pull/12" "$work/out"; then
  ok "a failed assignment warns but keeps the pull request"
else
  fail_case "a failed assignment warns but keeps the pull request" "$(cat "$work/out")"
fi

routes "{$none_open, $created, $assigned, $labelled}"
if api open-pr 0.1 >"$work/out" 2>&1; then
  fail_case "a malformed version is refused" "exit 0"
elif grep -q "MAJOR.MINOR.PATCH" "$work/out" && requests "assert r == [], r"; then
  ok "a malformed version is refused before any request"
else
  fail_case "a malformed version is refused before any request" "$(cat "$work/out")"
fi

if env -i PATH="$PATH" GITHUB_REPOSITORY=octo/coffee "$script" open-pr 0.1.0 >"$work/out" 2>&1; then
  fail_case "a missing token is explained" "exit 0"
elif grep -q "GITHUB_TOKEN is not set" "$work/out"; then
  ok "a missing token is explained"
else
  fail_case "a missing token is explained" "$(cat "$work/out")"
fi

if api push-everything >"$work/out" 2>&1; then
  fail_case "an unknown command is refused" "exit 0"
elif grep -q "Usage" "$work/out"; then
  ok "an unknown command is refused with the usage"
else
  fail_case "an unknown command is refused" "$(cat "$work/out")"
fi

sha=0123456789abcdef0123456789abcdef01234567
other=fedcba9876543210fedcba9876543210fedcba98
pulls_for_sha="\"GET /repos/octo/coffee/commits/$sha/pulls\""

routes "{$pulls_for_sha: {\"status\": 200, \"body\": [
  {\"merge_commit_sha\": \"$other\", \"head\": {\"ref\": \"feat/1-open\"}},
  {\"merge_commit_sha\": \"$sha\", \"head\": {\"ref\": \"release/0.1.0\"}}]}}"
if api merged-branch "$sha" >"$work/out" 2>"$work/err" && [[ $(cat "$work/out") == release/0.1.0 ]]; then
  ok "the merged branch is the pull request merged as that commit"
else
  fail_case "the merged branch is the pull request merged as that commit" "$(cat "$work/out" "$work/err")"
fi

routes "{$pulls_for_sha: {\"status\": 200, \"body\": [{\"merge_commit_sha\": \"$other\", \"head\": {\"ref\": \"feat/1-open\"}}]}}"
if api merged-branch "$sha" >"$work/out" 2>&1; then
  fail_case "a commit no pull request merged is refused" "exit 0: $(cat "$work/out")"
elif grep -q "No pull request was merged as $sha" "$work/out"; then
  ok "a commit no pull request merged is refused"
else
  fail_case "a commit no pull request merged is refused" "$(cat "$work/out")"
fi

if api merged-branch main >"$work/out" 2>&1; then
  fail_case "a malformed commit is refused" "exit 0"
elif grep -q "not a full commit SHA" "$work/out"; then
  ok "a malformed commit is refused"
else
  fail_case "a malformed commit is refused" "$(cat "$work/out")"
fi

routes '{"POST /repos/octo/coffee/git/refs": {"status": 201, "body": {"ref": "refs/tags/v0.1.0"}}}'
if api tag 0.1.0 "$sha" >"$work/out" 2>&1 && grep -q "v0.1.0" "$work/out" &&
  requests "assert json.loads(r[0]['body']) == {'ref': 'refs/tags/v0.1.0', 'sha': '$sha'}, r"; then
  ok "a released version tags its commit"
else
  fail_case "a released version tags its commit" "$(cat "$work/out")"
fi

routes '{"POST /repos/octo/coffee/git/refs": {"status": 422, "body": {"message": "Reference already exists"}}}'
if api tag 0.1.0 "$sha" >"$work/out" 2>&1; then
  fail_case "an existing tag is refused" "exit 0"
elif grep -q "v0.1.0 already exists" "$work/out" && grep -q "never reused" "$work/out"; then
  ok "an existing tag is refused, since versions are never reused"
else
  fail_case "an existing tag is refused" "$(cat "$work/out")"
fi

routes '{"POST /repos/octo/coffee/git/refs": {"status": 201, "body": {}}}'
if api tag v0.1.0 "$sha" >"$work/out" 2>&1; then
  fail_case "a malformed tag version is refused" "exit 0"
elif grep -q "MAJOR.MINOR.PATCH" "$work/out" && requests "assert r == [], r"; then
  ok "a malformed tag version is refused before any request"
else
  fail_case "a malformed tag version is refused before any request" "$(cat "$work/out")"
fi

routes "{$none_open, $created, $assigned, $labelled}"
api open-pr 0.1.0 >"$work/out" 2>&1
routes "{$none_open, \"POST /repos/octo/coffee/pulls\": {\"status\": 422, \"body\": {\"message\": \"Validation Failed\"}}}"
api open-pr 0.1.0 >>"$work/out" 2>&1
if grep -q "not-a-real-token" "$work/out"; then
  fail_case "the token never reaches the output" "$(cat "$work/out")"
else
  ok "the token never reaches the output"
fi

if [[ $failures -ne 0 ]]; then
  echo "$failures failing case(s)"
  exit 1
fi
echo "all cases pass"
