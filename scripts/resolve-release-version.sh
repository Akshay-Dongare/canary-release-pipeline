#!/usr/bin/env bash
# Resolves the release version from a release/MAJOR.MINOR.PATCH branch, the release branch a
# push to main merged (MERGED_REF), or a dry-run input.
set -euo pipefail

semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'

fail() {
  echo "::error::$1" >&2
  exit 1
}

[[ -n ${GITHUB_OUTPUT:-} ]] ||
  fail "GITHUB_OUTPUT is not set. Run inside GitHub Actions, or point GITHUB_OUTPUT at a file to run locally."

case ${EVENT_NAME:-} in
  push)
    ref=${REF_NAME:-}
    if [[ $ref == main ]]; then
      ref=${MERGED_REF:-}
      [[ $ref == release/* && ${ref#release/} =~ $semver ]] ||
        fail "main only takes release branches, but this push merged '$ref'. Merge release/MAJOR.MINOR.PATCH branches into main."
    fi
    version=${ref#release/}
    if [[ $ref != release/* || ! $version =~ $semver ]]; then
      fail "Branch '$ref' is not a release branch. Name release branches release/MAJOR.MINOR.PATCH, for example release/1.2.0."
    fi
    dry_run=false
    ;;
  workflow_dispatch)
    version=${INPUT_VERSION:-}
    [[ $version =~ $semver ]] ||
      fail "Version '$version' is not MAJOR.MINOR.PATCH. Start the dry run with a version such as 1.2.0."
    dry_run=true
    ;;
  *)
    fail "Event '${EVENT_NAME:-}' cannot start a release. The release workflow runs on a push to release/* or a manual dry run."
    ;;
esac

{
  echo "version=$version"
  echo "dry_run=$dry_run"
} >>"$GITHUB_OUTPUT"

if [[ $dry_run == true ]]; then mode="dry run"; else mode="release"; fi
echo "Resolved version $version ($mode)."
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
  echo "### Release $version ($mode)" >>"$GITHUB_STEP_SUMMARY"
fi
