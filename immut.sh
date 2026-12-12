#!/bin/bash
# immut.sh - Version 1.0
# Created: 2026-12-10
# Apply, remove, or inspect Linux immutable attributes on a local file or tree.
#
# Usage:
#   immut <lock|unlock|status> [--] PATH
#
# Features:
#   - Set or clear only the immutable attribute (+i/-i) without altering metadata
#   - Inspect complete tree immutability state read-only without root privileges
#   - Reject symlinks, special files, hard links, and / with fail-closed checks
#
# Author: Carlos HRG
# Role: Software Developer
# Organization: SYSETUP.COM
# License: MIT
# Website: SYSETUP.COM

set -euo pipefail

readonly IMMUT_SYNOPSIS='Usage: immut <lock|unlock|status> [--] PATH'
readonly IMMUT_ATTR_RE='^[-a-zA-Z]+$'

# Print error to stderr and exit with status (default 1).
# Inputs: $1 message, optional $2 status. Effects: terminates process.
_immut_die() {
  printf '%s\n' "$1" >&2
  exit "${2:-1}"
}

# Print usage error, synopsis, and help hint to stderr; exit 2.
# Inputs: $1 message. Effects: terminates process with exit 2.
_immut_usage_error() {
  printf '%s\n%s\n%s\n' "$1" "${IMMUT_SYNOPSIS}" 'Try: immut --help' >&2
  exit 2
}

# Print zero-argument brand banner and synopsis to stdout (builtin only).
# Inputs: none. Effects: stdout only.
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

# Print CLI help reference to stdout (builtin only).
# Inputs: none. Effects: stdout only.
_immut_help() {
  printf '%s\n\n%s\n' "${IMMUT_SYNOPSIS}" 'Commands:
  lock    Set immutable (+i) on PATH and descendants; report counts (root only).
  unlock  Clear immutable (-i) on PATH and descendants; report counts (root only).
  status  Report lock, unlock, or partial with object counts (read-only).

Rules:
  - Preserves owners, groups, permissions, ACLs, and other inode attributes.
  - Touches only PATH and descendants; ancestors and siblings stay intact.
  - Rejects symlinks and special files; lock/unlock also reject hard links and /.
  - Use -- before paths starting with -. Requires immutable filesystem support.
  - Run only on trusted, quiescent trees without open writers or nested mounts.

Help: -h, --help, or <command> --help
Exit: 0 ok/help | 1 privilege/change | 2 usage/dependency | 3 target/inspection'
}

# Read and validate inode attribute flags for one canonical path.
# Inputs: $1 path, optional $2 fail status (default 3). Outputs: flags on stdout.
_immut_attrs() {
  local attrs fail_code="${2:-3}"
  attrs="$(lsattr -d -- "$1")" \
    || _immut_die 'Cannot inspect inode attributes; immutable support is required.' "${fail_code}"
  attrs="${attrs%% *}"
  [[ "${attrs}" =~ ${IMMUT_ATTR_RE} ]] \
    || _immut_die 'Invalid inode attribute output.' "${fail_code}"
  printf '%s\n' "${attrs}"
}

# Validate target tree before mutation (type, hard links, attribute readability).
# Inputs: $1 canonical target path. Status: 0 valid, 3 invalid/unreadable.
_immut_validate() {
  local target="$1" invalid path
  [[ "${target}" != / && (-d "${target}" || -f "${target}") ]] \
    || _immut_die 'Target must be a regular file or directory other than /.' 3

  invalid="$(find -P "${target}" \
    '(' '!' -type 'd' '!' -type 'f' -o -type 'f' -links '+1' ')' -printf 'x' -quit)" \
    || _immut_die 'Cannot traverse target tree.' 3
  [[ -z "${invalid}" ]] \
    || _immut_die 'Unsupported object or hard-linked file.' 3

  # Check attribute readability across the entire tree before mutating anything.
  find -P "${target}" -print0 \
    | while IFS= read -r -d '' path; do
      _immut_attrs "${path}" >/dev/null
    done
}

# Apply +i or -i depth-first (children before parents), verify, and report state.
# Inputs: $1 canonical path, $2 flag (+i/-i). Outputs: 3-line summary. Status: 0/1/2.
_immut_apply() {
  local target="$1" flag="$2" target_state='' other_state='' report='' rc=0
  local path='' attrs='' obj_type='' extra=''
  local find_ok=0 chattr_ok=0 attrs_ok=0
  local locked_dirs=0 locked_files=0 unlocked_dirs=0 unlocked_files=0
  local total=0 modified=0 failed=0 failed_dirs=0 failed_files=0 failed_other=0

  if [[ "${flag}" == '+i' ]]; then
    target_state='locked'
    other_state='unlocked'
  elif [[ "${flag}" == '-i' ]]; then
    target_state='unlocked'
    other_state='locked'
  else
    _immut_die 'Invalid attribute operation.' 2
  fi

  if ! report="$(
    (
      find -P "${target}" -depth -print0 \
        && printf '\0'
    ) \
      | (
        while IFS= read -r -d '' path; do
          if [[ -z "${path}" ]]; then
            find_ok=1
            break
          fi
          total=$(( total + 1 ))

          if [[ ! -L "${path}" && -d "${path}" ]]; then
            obj_type='dir'
          elif [[ ! -L "${path}" && -f "${path}" ]]; then
            obj_type='file'
          else
            failed=$(( failed + 1 ))
            failed_other=$(( failed_other + 1 ))
            continue
          fi

          chattr_ok=1
          if ! chattr "${flag}" "${path}" >/dev/null; then
            chattr_ok=0
          fi

          attrs_ok=0
          if attrs="$(lsattr -d -- "${path}")"; then
            attrs="${attrs%% *}"
            if [[ "${attrs}" =~ ${IMMUT_ATTR_RE} ]]; then
              attrs_ok=1
            fi
          fi

          if (( attrs_ok == 1 )); then
            if [[ "${attrs}" == *i* ]]; then
              if [[ "${obj_type}" == 'dir' ]]; then
                locked_dirs=$(( locked_dirs + 1 ))
              else
                locked_files=$(( locked_files + 1 ))
              fi
            else
              if [[ "${obj_type}" == 'dir' ]]; then
                unlocked_dirs=$(( unlocked_dirs + 1 ))
              else
                unlocked_files=$(( unlocked_files + 1 ))
              fi
            fi
          fi

          if (( chattr_ok == 1 && attrs_ok == 1 )) \
            && [[ ("${flag}" == '+i' && "${attrs}" == *i*) || ("${flag}" == '-i' && "${attrs}" != *i*) ]]; then
            modified=$(( modified + 1 ))
          else
            failed=$(( failed + 1 ))
            if [[ "${obj_type}" == 'dir' ]]; then
              failed_dirs=$(( failed_dirs + 1 ))
            else
              failed_files=$(( failed_files + 1 ))
            fi
          fi
        done

        if (( total == 0 )); then
          printf '%s\n' 'Cannot traverse target tree.' >&2
          exit 1
        fi

        if [[ "${flag}" == '+i' ]]; then
          printf '%s (dirs=%d files=%d)\n' "${target_state}" "${locked_dirs}" "${locked_files}"
          printf '%s (dirs=%d files=%d)\n' "${other_state}" "${unlocked_dirs}" "${unlocked_files}"
        else
          printf '%s (dirs=%d files=%d)\n' "${target_state}" "${unlocked_dirs}" "${unlocked_files}"
          printf '%s (dirs=%d files=%d)\n' "${other_state}" "${locked_dirs}" "${locked_files}"
        fi

        if (( find_ok == 1 && failed == 0 )); then
          printf 'result: all objects %s successfully (total=%d modified=%d failed=0)\n' \
            "${target_state}" "${total}" "${modified}"
          exit 0
        fi

        if (( failed_other > 0 )); then
          extra=" failed_other=${failed_other}"
        fi
        if (( find_ok == 0 )); then
          printf 'result: traversal incomplete; not all objects were %s (processed=%d modified=%d failed=%d failed_dirs=%d failed_files=%d%s)\n' \
            "${target_state}" "${total}" "${modified}" "${failed}" "${failed_dirs}" "${failed_files}" "${extra}"
        else
          printf 'result: not all objects were %s (total=%d modified=%d failed=%d failed_dirs=%d failed_files=%d%s)\n' \
            "${target_state}" "${total}" "${modified}" "${failed}" "${failed_dirs}" "${failed_files}" "${extra}"
        fi
        exit 1
      )
  )"; then
    rc=1
  fi

  if [[ -n "${report}" ]]; then
    printf '%s\n' "${report}"
  fi
  return "${rc}"
}

# Inspect complete tree read-only and print buffered verdict on stdout.
# Inputs: $1 canonical path. Outputs: <state> (locked=N unlocked=M). Status: 0/3.
_immut_status() {
  local target="$1" report path attrs locked=0 unlocked=0 state='partial'
  if ! report="$(
    find -P "${target}" -print0 \
      | (
        while IFS= read -r -d '' path; do
          if [[ -L "${path}" || (! -f "${path}" && ! -d "${path}") ]]; then
            exit 3
          fi
          if ! attrs="$(lsattr -d -- "${path}")"; then
            exit 3
          fi
          attrs="${attrs%% *}"
          if [[ ! "${attrs}" =~ ${IMMUT_ATTR_RE} ]]; then
            exit 3
          fi
          if [[ "${attrs}" == *i* ]]; then
            locked=$(( locked + 1 ))
          else
            unlocked=$(( unlocked + 1 ))
          fi
        done
        if (( locked + unlocked == 0 )); then
          exit 3
        fi
        if (( locked == 0 )); then
          state='unlock'
        elif (( unlocked == 0 )); then
          state='lock'
        fi
        printf '%s (locked=%d unlocked=%d)\n' "${state}" "${locked}" "${unlocked}"
      )
  )"; then
    _immut_die 'Cannot inspect the complete tree; no state reported.' 3
  fi
  printf '%s\n' "${report}"
}

# Parse CLI arguments, check prerequisites, canonicalize target, and dispatch.
# Inputs: original "$@". Status: 0 ok/help, 1 privilege/change, 2 usage/deps, 3 target.
main() {
  if (( $# == 0 )); then
    _immut_banner
    return 0
  fi

  local cmd="$1" flag='' raw_path='' target='' lexical='' tool
  local -a tools=('find' 'lsattr' 'realpath')

  case "${cmd}" in
    -h | --help)
      (( $# == 1 )) \
        || _immut_usage_error 'Unexpected arguments with help option.'
      _immut_help
      return 0
      ;;
    lock)
      flag='+i'
      tools+=('chattr')
      ;;
    unlock)
      flag='-i'
      tools+=('chattr')
      ;;
    status) ;;
    -*) _immut_usage_error "Unknown option: ${cmd}" ;;
    *) _immut_usage_error "Unknown command: ${cmd}" ;;
  esac
  shift

  while (( $# > 0 )); do
    case "$1" in
      -h | --help)
        (( $# == 1 )) \
          || _immut_usage_error 'Unexpected arguments with help option.'
        _immut_help
        return 0
        ;;
      --)
        shift
        break
        ;;
      -*) _immut_usage_error "Unknown option: $1 (use -- before option-like paths)." ;;
      *) break ;;
    esac
  done

  if (( $# != 1 )) || [[ -z "$1" ]]; then
    _immut_usage_error 'Expected exactly one non-empty PATH.'
  fi
  raw_path="$1"

  if [[ "${cmd}" != 'status' ]] && (( EUID != 0 )); then
    _immut_die 'Unauthorized: root privileges required.' 1
  fi

  for tool in "${tools[@]}"; do
    command -v "${tool}" >/dev/null \
      || _immut_die "Missing required command: ${tool}" 2
  done

  # Append a sentinel so command substitution preserves trailing newlines.
  target="$(
    realpath -e -- "${raw_path}" \
      && printf 'x'
  )" \
    || _immut_die 'Target must exist.' 3
  target="${target%$'\n'x}"

  lexical="$(
    realpath -es -- "${raw_path}" \
      && printf 'x'
  )" \
    || _immut_die 'Invalid target path.' 3
  lexical="${lexical%$'\n'x}"

  [[ "${target}" == "${lexical}" ]] \
    || _immut_die 'Symlink paths are unsupported.' 3

  if [[ "${cmd}" == 'status' ]]; then
    _immut_status "${target}"
    return 0
  fi

  _immut_validate "${target}"
  _immut_apply "${target}" "${flag}"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
