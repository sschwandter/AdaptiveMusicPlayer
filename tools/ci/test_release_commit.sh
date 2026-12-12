#!/bin/bash
set -euo pipefail

guard="$(dirname "$0")/verify_release_commit.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# The guard needs only shell builtins. No credentials or external commands.
check_guard() {
  local created=$1 release=$2 expected=$3 tag=${4-AdaptiveMusicPlayer-v1.2.3}
  local tested=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa status=0
  : > "$tmp/output"
  env -i PATH="$tmp" RELEASE_CREATED="$created" RELEASE_SHA="$release" \
    CI_SHA="$tested" TAG_NAME="$tag" GITHUB_OUTPUT="$tmp/output" \
    /bin/bash "$guard" > "$tmp/log" 2>&1 || status=$?

  case "$expected" in
    sign) [[ $status == 0 && $(cat "$tmp/output") == can_sign=true ]] ;;
    skip) [[ $status == 0 && ! -s "$tmp/output" ]] ;;
    block)
      [[ $status == 1 && ! -s "$tmp/output" ]]
      grep -Fq "tag ${tag:-<missing>}. Release SHA ${release:-<missing>}, tested SHA $tested." "$tmp/log"
      ;;
  esac
}

check_guard true aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa sign
check_guard true bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb block
check_guard true "" block
check_guard true aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa block ""
check_guard false aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa skip
check_guard "" "" skip
