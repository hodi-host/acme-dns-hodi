#!/usr/bin/env sh
# DNS-01 hook for certbot and lego, for zones managed at Hodi. Same code as the acme.sh
# plugin (dns_hodi.sh, which must sit next to this file), with the few acme.sh helpers it
# needs written out below.
#
# certbot:
#   certbot certonly --manual --preferred-challenges dns \
#     --manual-auth-hook "/path/hodi-hook.sh auth" \
#     --manual-cleanup-hook "/path/hodi-hook.sh cleanup" \
#     -d example.com -d '*.example.com'
#
# lego (exec provider):
#   EXEC_PATH=/path/hodi-hook.sh lego --dns exec -d example.com run
#
# The API key comes from HODI_API_KEY, else from the file named by HODI_CONFIG
# (default /etc/hodi/acme.conf, a line HODI_API_KEY=hodi_sk_..., mode 600): renewals run
# from a timer, without your shell's environment.
#
# Requires curl.

set -u

HODI_HOOK_DIR="$(cd "$(dirname "$0")" && pwd)"
HODI_CONFIG="${HODI_CONFIG:-/etc/hodi/acme.conf}"
# Hodi's name servers pick a change up within a minute.
HODI_PROPAGATION="${HODI_PROPAGATION:-60}"

_info() { echo "hodi: $*" >&2; }
_err() { echo "hodi: error: $*" >&2; }
_debug() { [ -n "${HODI_DEBUG:-}" ] && echo "hodi: debug: $*" >&2; return 0; }
_debug2() { _debug "$@"; }
_sleep() { sleep "$1"; }
_lower_case() { tr '[:upper:]' '[:lower:]'; }
_contains() { echo "$1" | grep -F -- "$2" >/dev/null; }
_egrep_o() { grep -E -o -- "$1"; }
_head_n() { head -n "$1"; }
_readaccountconf_mutable() { :; }
_saveaccountconf_mutable() { :; }
_get() { curl -sS --max-time 60 -H "$_H1" -H "$_H2" "$1"; }
_post() { curl -sS --max-time 60 -X "${4:-POST}" -H "$_H1" -H "$_H2" -H "Content-Type: ${5:-application/json}" --data-binary "$1" "$2"; }

if [ ! -f "$HODI_HOOK_DIR/dns_hodi.sh" ]; then
  _err "dns_hodi.sh must be in $HODI_HOOK_DIR"
  exit 1
fi
# shellcheck source=dns_hodi.sh
. "$HODI_HOOK_DIR/dns_hodi.sh"

if [ -z "${HODI_API_KEY:-}" ] && [ -r "$HODI_CONFIG" ]; then
  HODI_API_KEY="$(sed -n 's/^[[:space:]]*HODI_API_KEY[[:space:]]*=[[:space:]]*"\{0,1\}\([^"]*\)"\{0,1\}[[:space:]]*$/\1/p' "$HODI_CONFIG" | head -n 1)"
fi
export HODI_API_KEY="${HODI_API_KEY:-}" HODI_API_URL="${HODI_API_URL:-}"

case "${1:-}" in
auth)
  # certbot: CERTBOT_DOMAIN is the name being validated (example.com for *.example.com too).
  dns_hodi_add "_acme-challenge.${CERTBOT_DOMAIN:?not run by certbot}" "${CERTBOT_VALIDATION:?}" || exit 1
  _info "waiting ${HODI_PROPAGATION}s for the name servers"
  sleep "$HODI_PROPAGATION"
  ;;
cleanup)
  if [ $# -ge 3 ]; then
    dns_hodi_rm "${2%.}" "$3" || exit 1   # lego
  else
    dns_hodi_rm "_acme-challenge.${CERTBOT_DOMAIN:?not run by certbot}" "${CERTBOT_VALIDATION:?}" || exit 1
  fi
  ;;
present)
  # lego: present <fqdn of the record, with its trailing dot> <value>. lego waits for the
  # record itself (EXEC_PROPAGATION_TIMEOUT, EXEC_POLLING_INTERVAL).
  [ $# -ge 3 ] || exit 2
  dns_hodi_add "${2%.}" "$3" || exit 1
  ;;
*)
  echo "usage: $0 auth|cleanup (certbot), present|cleanup <fqdn> <value> (lego)" >&2
  exit 2
  ;;
esac
