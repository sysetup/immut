#!/bin/bash
# immut.sh - Version 2.0
# Created: 2026-12-10
# Apply, remove, or inspect Linux immutable attributes on a local file or tree.
#
# Usage:
#   immut <lock|unlock|status> [--] PATH
#   ./immut.sh <lock|unlock|status> [--] PATH
#
# Features:
#   - Inspect the target and its descendants without root privileges
#   - Reject symlinks and special files, plus hard-linked files and / for changes
#   - Change only the immutable flag with chattr -R and verify the final state
#
# Author: Carlos HRG
# Role: Software Developer
# Organization: SYSETUP.COM
# License: MIT
# Website: SYSETUP.COM

set -euo pipefail
export LC_ALL='C'

readonly IMMUT_SYNOPSIS='Usage: immut <lock|unlock|status> [--] PATH'
# e2fsprogs prints 22 flag columns. Only the dash placeholder may repeat.
readonly IMMUT_ATTR_RE='^[-aAcCdDeEFijmPsStTuxINV]{22}$'
readonly IMMUT_REPEAT_RE='([[:alpha:]]).*\1'

# Print $1 to stderr and exit with status $2 (default 1).
_immut_die() {
  printf '%s\n' "$1" >&2
  exit "${2:-1}"
}

# Print $1, IMMUT_SYNOPSIS and help hint to stderr, then exit 2.
_immut_usage_error() {
  printf '%s\n%s\n%s\n' "$1" "${IMMUT_SYNOPSIS}" 'Try: immut --help' >&2
  exit 2
}

# Print the zero-argument banner and IMMUT_SYNOPSIS to stdout (builtins only).
_immut_banner() {
  printf '%s\n%s\n%s\n' '   ____             __
  / __/_ _____ ___ / /___ _____ _/|
 _\ \/ // (_-</ -_) __/ // / _ > _<
/___/\_, /___/\__/\__/\_,_/ .__//
    /___/                /_/
> Systems development company.
immut - Apply, remove, or inspect Linux immutable attributes.' \
    "${IMMUT_SYNOPSIS}" \
    'Try: immut --help'
}

# Print help using IMMUT_SYNOPSIS. No arguments, external tools or side effects.
_immut_help() {
  printf '%s\n\n%s\n' "${IMMUT_SYNOPSIS}" 'Commands:
  lock    Set immutable (+i) recursively as root.
  unlock  Clear immutable (-i) recursively as root.
  status  Inspect PATH and its descendants without changing them.

Use -- before a path starting with -. Use -h or --help alone or after a command.
Try ./immut.sh status -- -example

Use a trusted, idle local file or tree without writers or nested mounts.
Symlinks and special files are rejected. Changes also reject / and hard-linked
files. Changes require immutable attribute support and may be partial on error.

A complete result shows lock, unlock or partial and both observed counts.
Check the exit code even when counts match. Inspect with status before retrying.
Exit: 0 ok/help | 1 privilege/change | 2 usage/dependency | 3 target/inspection'
}

# Inspect an absolute target for a command, optionally checking a prior total.
# Publish IMMUT_STATE and counts only on success. Exit 3 before changes or 1 after.
_immut_inspect() {
  local target="$1" policy="$2" expected="${3:-0}" kind links path record attrs counts locked=0 unlocked=0
  [[ "${policy}" == 'status' || "${target}" != / ]] || _immut_die 'Refusing to change /.' 3

  # A failed read with leftover bytes in kind indicates a truncated record.
  # The lsattr sentinel preserves the final LF even when the path ends in LF.
  if ! counts="$(
    find -P "${target}" -printf '%y\0%n\0%p\0' \
      | (
        while IFS= read -r -d '' kind; do
          IFS= read -r -d '' links \
            || exit 3
          IFS= read -r -d '' path \
            || exit 3
          [[ "${links}" =~ ^[1-9][0-9]*$ ]] \
            || exit 3
          if (( locked + unlocked == 0 )); then
            [[ "${path}" == "${target}" ]] \
              || exit 3
          else
            [[ "${path}" == "${target%/}/"?* && "/${path}/" != */../* ]] \
              || exit 3
          fi
          case "${kind}" in
            d) ;;
            f)
              [[ "${policy}" == 'status' || "${links}" == 1 ]] \
                || exit 3
              ;;
            *) exit 3 ;;
          esac
          record="$(
            lsattr -d -- "${path}" \
              && printf 'x'
          )" \
            || exit 3
          attrs="${record%% *}"
          [[ "${record}" == "${attrs} ${path}"$'\n'x ]] \
            || exit 3
          [[ "${attrs}" =~ ${IMMUT_ATTR_RE} && ! "${attrs}" =~ ${IMMUT_REPEAT_RE} ]] \
            || exit 3
          if [[ "${attrs}" == *i* ]]; then
            locked=$(( locked + 1 ))
          else
            unlocked=$(( unlocked + 1 ))
          fi
        done
        [[ -z "${kind}" ]] \
          || exit 3
        (( locked + unlocked > 0 )) \
          || exit 3
        printf '%d %d\n' "${locked}" "${unlocked}"
      )
  )"; then
    if (( expected == 0 )); then
      _immut_die 'Cannot inspect the complete tree. Check object types, links and attributes.' 3
    fi
    _immut_die 'Final inspection failed. The result is unverified and changes may be partial.'
  fi
  locked="${counts% *}"
  unlocked="${counts#* }"
  if (( expected && locked + unlocked != expected )); then
    _immut_die 'Object count changed. The result is unverified and changes may be partial.'
  fi
  IMMUT_LOCKED="${locked}"
  IMMUT_UNLOCKED="${unlocked}"
  IMMUT_STATE='partial'
  if (( locked == 0 )); then
    IMMUT_STATE='unlock'
  elif (( unlocked == 0 )); then
    IMMUT_STATE='lock'
  fi
}

# Given a parsed command, path and sufficient privilege, inspect and apply at most once.
# Print observed counts or diagnostics. Return 0 on success, 1 on failure.
# Exit 2 for missing tools, 3 for invalid targets.
_immut_run() {
  local cmd="$1" raw_path="$2" prefix='' rest target tool flag='' native=0 total
  local -a tools=('find' 'lsattr' 'realpath')
  case "${cmd}" in
    lock) flag='+i' ;;
    unlock) flag='-i' ;;
    status) ;;
    *) _immut_die 'Invalid command.' 2 ;;
  esac
  [[ -z "${flag}" ]] || tools+=('chattr')
  for tool in "${tools[@]}"; do
    command -v "${tool}" >/dev/null || _immut_die "Missing required command: ${tool}" 2
  done

  # Check original prefixes before a slash or .. can hide a symlink.
  [[ -e "${raw_path}" ]] || _immut_die 'Target must exist.' 3
  rest="${raw_path}/"
  while [[ -n "${rest}" ]]; do
    prefix+="${rest%%/*}"
    [[ ! -L "${prefix}" ]] || _immut_die 'Symlink paths are unsupported.' 3
    prefix+='/'
    rest="${rest#*/}"
  done

  # A sentinel preserves trailing newlines in the resolved path.
  target="$(realpath -e -- "${raw_path}" && printf 'x')" || _immut_die 'Target must exist.' 3
  [[ "${target}" == /*$'\n'x ]] || _immut_die 'Cannot resolve absolute target.' 3
  target="${target%$'\n'x}"

  _immut_inspect "${target}" "${cmd}"
  if [[ -n "${flag}" && "${IMMUT_STATE}" != "${cmd}" ]]; then
    total=$(( IMMUT_LOCKED + IMMUT_UNLOCKED ))
    chattr -R "${flag}" "${target}" >/dev/null || native="$?"
    if (( native )); then
      printf 'chattr failed with exit code %d.\n' "${native}" >&2
    fi
    _immut_inspect "${target}" "${cmd}" "${total}"
  fi
  printf '%s (locked=%d unlocked=%d)\n' "${IMMUT_STATE}" "${IMMUT_LOCKED}" "${IMMUT_UNLOCKED}"
  if [[ "${cmd}" != 'status' && "${IMMUT_STATE}" != "${cmd}" ]]; then
    _immut_die 'Some objects did not reach the requested state.'
  fi
  (( native == 0 ))
}

# Parse original arguments before privileges or tools. Exit 0 for guidance, 2 for
# syntax, 1 for denied or failed changes, otherwise return the action status.
main() {
  if (( $# == 0 )); then
    _immut_banner
    return 0
  fi
  local cmd="$1"
  case "${cmd}" in
    lock | unlock | status) shift ;;
    -h | --help) ;;
    *) _immut_usage_error 'Expected lock, unlock or status.' ;;
  esac
  case "${1-}" in
    -h | --help)
      (( $# == 1 )) || _immut_usage_error 'Unexpected arguments with help option.'
      _immut_help
      return 0
      ;;
    --) shift ;;
    -*) _immut_usage_error 'Unknown option. Use -- before option-like paths.' ;;
  esac
  if (( $# != 1 )) || [[ -z "$1" ]]; then
    _immut_usage_error 'Expected exactly one non-empty PATH.'
  fi
  if [[ "${cmd}" != 'status' ]] && (( EUID != 0 )); then
    _immut_die 'Unauthorized: root privileges required.'
  fi
  _immut_run "${cmd}" "$1"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
