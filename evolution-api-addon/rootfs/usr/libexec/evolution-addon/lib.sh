#!/usr/bin/env bash
# Shared helpers for S6-Overlay services of this add-on.

RUN_ENV_DIR="/run/addon-env"
RUN_ENV_FILE="${RUN_ENV_DIR}/env.sh"
OPTIONS_FILE="/data/options.json"

# Read an option from options.json with legacy UPPERCASE key compatibility.
# Never uses jq "//" so boolean false is respected.
get_opt() {
  local primary="$1" legacy="${2:-}" default="${3:-}" val
  val=$(jq -r --arg p "${primary}" --arg l "${legacy}" \
    'if has($p) and .[$p] != null then .[$p] elif ($l != "" and has($l) and .[$l] != null) then .[$l] else null end as $v | if $v == null then "" elif ($v | type) == "string" then $v else ($v | tostring) end' \
    "${OPTIONS_FILE}" 2>/dev/null || true)
  if [ -z "${val}" ]; then
    printf '%s' "${default}"
  else
    printf '%s' "${val}"
  fi
}

url_encode() {
  jq -rn --arg s "$1" '$s | @uri'
}

# Export runtime environment merged by addon-config oneshot.
load_env() {
  if [ ! -f "${RUN_ENV_FILE}" ]; then
    echo "Missing addon environment file: ${RUN_ENV_FILE}" >&2
    exit 1
  fi
  set -a
  # shellcheck disable=SC1090
  source "${RUN_ENV_FILE}"
  set +a
}

# Escape SQL string literal (single quotes doubled). Standard-conforming strings.
sql_str() {
  printf '%s' "$1" | sed "s/'/''/g"
}

sql_ident() {
  local s
  s=$(printf '%s' "$1" | sed 's/"/""/g')
  printf '"%s"' "${s}"
}
