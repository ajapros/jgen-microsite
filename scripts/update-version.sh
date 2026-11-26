#!/usr/bin/env bash
# Keep jgen_version and chenile_version in _config.yml on the latest JGen release.
#
#   jgen_version     the latest release of rajakolluru/chenile-gen (GitHub releases)
#   chenile_version  the Chenile version that release generates projects for (chenileVersion in
#                    jgen-base config.json at the release tag)
#
# Never downgrades: a version set by hand ahead of the release survives (FORCE=1 overrides).
#
# Usage:
#   scripts/update-version.sh                 # latest release
#   scripts/update-version.sh 2.5.2           # an explicit JGen version
set -euo pipefail

REPO="rajakolluru/chenile-gen"
CONFIG="$(dirname "$0")/../_config.yml"

if [[ -n "${1:-}" ]]; then
  JGEN="$1"
else
  JGEN="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" \
    | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n1 || true)"
fi
if ! [[ "$JGEN" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Could not determine the latest JGen release (got '${JGEN:-}'). Leaving _config.yml unchanged." >&2
  exit 0
fi

CHENILE="$(curl -fsSL "https://raw.githubusercontent.com/${REPO}/${JGEN}/jgen/jgen-base/src/main/resources/config.json" \
  | sed -n 's/.*"chenileVersion" *: *"\([^"]*\)".*/\1/p' | head -n1 || true)"
if ! [[ "$CHENILE" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Could not read chenileVersion for JGen $JGEN (got '${CHENILE:-}'). Leaving _config.yml unchanged." >&2
  exit 0
fi

current() { sed -n "s/^$1:[[:space:]]*\"\{0,1\}\([^\"]*\)\"\{0,1\}[[:space:]]*\$/\1/p" "$CONFIG"; }

# Set key to version unless the current value is already that or higher.
bump() {
  local key="$1" version="$2" now
  now="$(current "$key")"
  if [[ "$now" == "$version" ]]; then echo "$key already $version"; return; fi
  if [[ -n "$now" && "${FORCE:-}" != "1" && "$(printf '%s\n%s\n' "$now" "$version" | sort -V | tail -n1)" == "$now" ]]; then
    echo "$key is $now (ahead of $version), not downgrading"; return
  fi
  local tmp; tmp="$(mktemp)"
  sed "s/^$key:.*/$key: \"$version\"/" "$CONFIG" > "$tmp" && mv "$tmp" "$CONFIG"
  echo "$key: $now -> $version"
}

bump jgen_version "$JGEN"
bump chenile_version "$CHENILE"
