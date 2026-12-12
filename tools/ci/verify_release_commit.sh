#!/bin/bash
set -euo pipefail

# Release Please is skipped on ordinary pushes and can also report no release.
if [[ ${RELEASE_CREATED:-} != true ]]; then
  exit 0
fi

if [[ -z ${TAG_NAME:-} || -z ${RELEASE_SHA:-} || -z ${CI_SHA:-} || $RELEASE_SHA != "$CI_SHA" ]]; then
  printf 'Signing blocked for tag %s. Release SHA %s, tested SHA %s. Preserve the release and tag for inspection. See CONTRIBUTING.md.\n' \
    "${TAG_NAME:-<missing>}" "${RELEASE_SHA:-<missing>}" "${CI_SHA:-<missing>}" >&2
  exit 1
fi

echo 'can_sign=true' >> "$GITHUB_OUTPUT"
