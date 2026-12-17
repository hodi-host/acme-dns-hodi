#!/usr/bin/env sh
# shellcheck disable=SC2034
dns_hodi_info='Hodi
Site: hodi.host
Docs: github.com/hodi-host/acme-dns-hodi
Options:
 HODI_API_KEY API key, created on hodi.host/api/keys/ with "change" access
Author: Hodi <support@hodi.host>
'

# DNS-01 for zones managed at Hodi (domains registered at Hodi, domains of a Hodi hosting),
# through the Hodi REST API: GET and PATCH /api/v1/domains/{domain}/dns.
#
#   export HODI_API_KEY="hodi_sk_..."
#   acme.sh --issue --dns dns_hodi -d example.com -d '*.example.com'

HODI_API_DEFAULT="https://hodi.host/api/v1"
HODI_TTL=300

########  Public functions #####################

# Usage: dns_hodi_add _acme-challenge.www.example.com "XKrxpRBosdIKFzxW_CT3KLZNf6q0HG9i01zxXp5CPBs"
dns_hodi_add() {
  fulldomain="$(echo "$1" | _lower_case)"
  txtvalue="$2"

  _hodi_init || return 1
  if ! _hodi_zone "$fulldomain"; then
    _err "No Hodi DNS zone found for $fulldomain"
    return 1
  fi
  _debug _hodi_zone "$_hodi_zone"

  # The PATCH is locked on the zone serial: a concurrent change (the second value of a
  # wildcard + apex certificate, a person in the client area) answers 409, so read again.
  _hodi_try=0
  while [ "$_hodi_try" -lt 5 ]; do
    _hodi_try=$((_hodi_try + 1))
    _hodi_list "$fulldomain" || return 1
    if _hodi_line_of "$txtvalue" >/dev/null; then
      _info "TXT record already present"
      return 0
    fi
    _hodi_body="{\"serial\":\"$_hodi_serial\",\"changes\":[{\"action\":\"add\",\"name\":\"$fulldomain.\",\"type\":\"TXT\",\"data\":[\"$txtvalue\"],\"ttl\":$HODI_TTL}]}"
    if _hodi_api PATCH "/domains/$_hodi_zone/dns" "$_hodi_body"; then
      _info "TXT record added"
      return 0
    fi
    [ "$_hodi_error" = "conflict" ] || return 1
    _debug "Zone changed meanwhile, retrying"
    _sleep 2
  done
  _err "The zone kept changing, giving up"
  return 1
}

# Usage: dns_hodi_rm _acme-challenge.www.example.com "XKrxpRBosdIKFzxW_CT3KLZNf6q0HG9i01zxXp5CPBs"
dns_hodi_rm() {
  fulldomain="$(echo "$1" | _lower_case)"
  txtvalue="$2"

  _hodi_init || return 1
  if ! _hodi_zone "$fulldomain"; then
    _err "No Hodi DNS zone found for $fulldomain"
    return 1
  fi

  _hodi_try=0
  while [ "$_hodi_try" -lt 5 ]; do
    _hodi_try=$((_hodi_try + 1))
    _hodi_list "$fulldomain" || return 1
    _hodi_line="$(_hodi_line_of "$txtvalue")" || _hodi_line=""
    if [ -z "$_hodi_line" ]; then
      _info "TXT record not found, nothing to remove"
      return 0
    fi
    _hodi_body="{\"serial\":\"$_hodi_serial\",\"changes\":[{\"action\":\"remove\",\"line_index\":$_hodi_line}]}"
    if _hodi_api PATCH "/domains/$_hodi_zone/dns" "$_hodi_body"; then
      _info "TXT record removed"
      return 0
    fi
    [ "$_hodi_error" = "conflict" ] || return 1
    _sleep 2
  done
  _err "The zone kept changing, giving up"
  return 1
}

####################  Private functions below ##################################

_hodi_init() {
  HODI_API_KEY="${HODI_API_KEY:-$(_readaccountconf_mutable HODI_API_KEY)}"
  HODI_API_URL="${HODI_API_URL:-$(_readaccountconf_mutable HODI_API_URL)}"
  if [ -z "$HODI_API_KEY" ]; then
    _err "HODI_API_KEY is not set. Create a key on https://hodi.host/api/keys/ and export it."
    return 1
  fi
  _saveaccountconf_mutable HODI_API_KEY "$HODI_API_KEY"
  # Only kept when set (staging or a local copy), so the default can move.
  if [ -n "$HODI_API_URL" ]; then
    _saveaccountconf_mutable HODI_API_URL "$HODI_API_URL"
  fi
  _hodi_base="${HODI_API_URL:-$HODI_API_DEFAULT}"
  return 0
}

# Finds the zone holding $1: tries _acme-challenge.www.example.com's parents, the longest
# first, until the API knows one. Sets _hodi_zone.
_hodi_zone() {
  _hodi_i=2
  while true; do
    _hodi_h="$(printf "%s" "$1" | cut -d . -f "$_hodi_i"-)"
    if [ -z "$_hodi_h" ] || ! _contains "$_hodi_h" "."; then
      return 1
    fi
    if _hodi_api GET "/domains/$_hodi_h/dns?type=TXT&name=_acme-challenge.$_hodi_h"; then
      # The API answers with the zone it really used (it drops a leading "www.").
      _hodi_zone="$(echo "$_hodi_response" | _egrep_o '"zone" *: *"[^"]*"' | _head_n 1 | cut -d '"' -f 4)"
      [ -n "$_hodi_zone" ] || _hodi_zone="$_hodi_h"
      return 0
    fi
    # Anything but "this is not one of your zones" stops the search (bad key, rate limit...).
    if [ "$_hodi_error" != "not_found" ]; then
      return 1
    fi
    _hodi_i=$((_hodi_i + 1))
  done
}

# TXT records of $1 in the zone. Sets _hodi_serial and _hodi_records (one record per line).
_hodi_list() {
  _hodi_api GET "/domains/$_hodi_zone/dns?type=TXT&name=$1" || return 1
  _hodi_serial="$(echo "$_hodi_response" | _egrep_o '"serial" *: *"[0-9]+"' | _egrep_o '[0-9]+')"
  if [ -z "$_hodi_serial" ]; then
    _err "Could not read the zone serial"
    return 1
  fi
  _hodi_records="$(echo "$_hodi_response" | tr -d '\n' | sed 's/{"line_index"/\
{"line_index"/g')"
  return 0
}

# Prints the line_index of the TXT record whose value is $1, nothing if absent.
_hodi_line_of() {
  _hodi_found="$(echo "$_hodi_records" | grep -F "\"$1\"" | _head_n 1 | _egrep_o '"line_index" *: *[0-9]+' | _egrep_o '[0-9]+')"
  [ -n "$_hodi_found" ] || return 1
  echo "$_hodi_found"
}

# _hodi_api METHOD /path [json body]. Sets _hodi_response and, on failure, _hodi_error.
_hodi_api() {
  _hodi_error=""
  export _H1="Authorization: Bearer $HODI_API_KEY"
  export _H2="Accept: application/json"
  if [ "$1" = "GET" ]; then
    _hodi_response="$(_get "$_hodi_base$2")"
  else
    _hodi_response="$(_post "$3" "$_hodi_base$2" "" "$1" "application/json")"
  fi
  _hodi_rc="$?"
  _debug2 _hodi_response "$_hodi_response"
  if [ "$_hodi_rc" != "0" ] || [ -z "$_hodi_response" ]; then
    _hodi_error="network"
    _err "Could not reach the Hodi API ($_hodi_base)"
    return 1
  fi
  if _contains "$_hodi_response" '"error"'; then
    _hodi_error="$(echo "$_hodi_response" | _egrep_o '"code" *: *"[a-z_]+"' | _head_n 1 | cut -d '"' -f 4)"
    _hodi_message="$(echo "$_hodi_response" | _egrep_o '"message" *: *"[^"]*"' | _head_n 1 | cut -d '"' -f 4)"
    # Zone discovery expects not_found on parents; the 409 retry is the caller's.
    if [ "$_hodi_error" != "not_found" ] && [ "$_hodi_error" != "conflict" ]; then
      _err "Hodi API: $_hodi_error $_hodi_message"
    fi
    return 1
  fi
  return 0
}
