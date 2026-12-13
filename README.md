# immut

```text
   ____             __
  / __/_ _____ ___ / /___ _____ _/|
 _\ \/ // (_-</ -_) __/ // / _ > _<
/___/\_, /___/\__/\__/\_,_/ .__//
    /___/                /_/
> Systems development company.
```

[SYSETUP.COM](https://sysetup.com) · [Installation](#installation) · [Usage](#usage) · [CLI Reference](#cli-reference) · [Security Model](#security-model) · [Verification](#verification) · [License](#license)

`immut` (`immut.sh`) is a single-file Bash utility for Linux system administrators and DevOps operators that sets, clears, or inspects the immutable inode attribute (`+i` / `-i`) across one trusted local file or directory tree. **Status:** `active`.

It modifies strictly the immutable flag while leaving owners, groups, permission modes, ACLs, modification times, and unrelated inode attributes untouched. There are no configuration files, persistent state, ACL-tool dependencies, automatic privilege elevation, or fallbacks when the filesystem does not support immutable attributes.

## Key Capabilities

- **Metadata-preserving immutability:** Applies `chattr +i` or `chattr -i` without altering ownership, modes, ACLs, existing read/execute access, or unrelated flags such as append-only (`a`).
- **Fail-closed target validation:** Canonicalizes the target path, rejects symlinked paths and special files, and blocks hard-linked regular files and `/` before mutating anything.
- **Verified recursive changes.** Reads every object's attributes before making changes. If any object needs a change, runs `chattr -R` once, then checks the whole tree again with `lsattr`, even if `chattr` reports an error.
- **Unprivileged read-only inspection:** Runs `status` without root privileges and buffers output until the entire tree is inspected, preventing misleading partial verdicts.
- **Safe path handling:** Streams paths using NUL delimiters and sentinel-safe canonicalization so hidden files, spaces, trailing newlines, and option-like names (via `--`) are handled cleanly.

## Extra Value Over chattr

`immut` wraps native `chattr -R` rather than replacing it. Its value lies in the safety guardrails, verification, and operational contract around the underlying command:

- **Root-path guard:** Refuses `/` before running `chattr`, preventing accidental filesystem-wide locks from typos or empty variable expansion (for example, `"$DIR/"` when `DIR` is unset).
- **Out-of-tree blast-radius protection:** Rejects symlinked path prefixes, special files, and hard-linked regular files (such as shared objects in local Git clones or hard-linked backups) so changes cannot silently affect inodes outside the target tree.
- **Consolidated verification:** Replaces raw `chattr`/`lsattr` output with pre- and post-change inspection, object-count checks, and a single-line `lock`, `unlock`, or `partial` verdict.
- **Automation-ready contract:** Adds idempotent no-op runs, unprivileged `status` inspection, and distinct exit codes (`0`–`3`) suited to scripts, runbooks, and shared administration.

For quick manual toggles on a trusted tree you already verify yourself, running `sudo chattr -R +i/-i -- <dir>` directly is simpler and faster; `immut` invokes `lsattr -d` per object before and after changes to enforce these guarantees.

## Prerequisites

- **Operating system:** GNU/Linux with standard GNU userland (for example, Debian, Ubuntu, RHEL/Rocky/Alma, or Arch; tested on Debian stable). Not portable to macOS, BSD, Alpine/BusyBox, or Windows.
- All three commands require GNU Bash 4+ at `/bin/bash`, GNU `realpath`, GNU `find`, and `lsattr` from e2fsprogs. Only `lock` and `unlock` require `chattr`. The optional installation steps use GNU `install`.
- Inspection requires GNU regex backreferences in Bash and the `lsattr -d` text format observed with e2fsprogs 1.47.2. Each record must contain 22 flag columns, one space, the exact absolute path, and a final LF. Only dashes and known flag letters are accepted. Each letter may appear at most once.
- **Filesystem:** A local filesystem with immutable inode attribute support (for example, `ext4`, `xfs`, or `btrfs`).
- Changes require effective UID `0` and kernel permission to change `i` (`CAP_LINUX_IMMUTABLE`). The read-only `status` command requires enough access to traverse the target and read all attributes.

## Installation

Install `immut` from a local clone of this repository by copying `immut.sh` and `man/immut.1` into standard `PATH` and manual directories. The script never self-installs or edits shell startup files.

### Preflight

Review the source and check the chosen destinations before a first install. Stop if the checks fail, including when a command, file, or dangling symlink already exists. For a user-only install, check `$HOME/.local/bin/immut` and `$HOME/.local/share/man/man1/immut.1` instead of the system paths.

```bash
! command -v immut &&
  test ! -e /usr/local/bin/immut &&
  test ! -L /usr/local/bin/immut &&
  test ! -e /usr/local/share/man/man1/immut.1 &&
  test ! -L /usr/local/share/man/man1/immut.1
```

### System-wide (Recommended)

Confirm that no package owns the destinations using `dpkg -S /usr/local/bin/immut /usr/local/share/man/man1/immut.1` or `rpm -qf /usr/local/bin/immut /usr/local/share/man/man1/immut.1` as appropriate. Stop if ownership is uncertain. Verify that the destination directories and their ancestors are under administrator control. The following commands create or set permissions on the target directories and install a root-owned executable (`0755`) and section-1 manual (`0644`) for all users. Installation leaves the immutable flag unset. Use the full path because `sudo` search paths vary by host.

```bash
sudo install -d -m 0755 /usr/local/bin &&
  sudo install -m 0755 ./immut.sh /usr/local/bin/immut &&
  sudo install -d -m 0755 /usr/local/share/man/man1 &&
  sudo install -m 0644 ./man/immut.1 /usr/local/share/man/man1/immut.1
```

### User-only (Alternative)

Installs a private `$USER` executable (`0700`) at `$HOME/.local/bin/immut` and manual (`0600`) at `$HOME/.local/share/man/man1/immut.1` without `sudo`:

```bash
install -d -m 0700 "$HOME/.local/bin" &&
  install -m 0700 ./immut.sh "$HOME/.local/bin/immut" &&
  install -d -m 0700 "$HOME/.local/share/man/man1" &&
  install -m 0600 ./man/immut.1 "$HOME/.local/share/man/man1/immut.1"
```

- **PATH setup:** If `$HOME/.local/bin` is not in `$PATH`, add `export PATH="$HOME/.local/bin:$PATH"` manually to your shell profile (not modified automatically).
- Use the user-owned copy for inspection and help. For privileged changes, use an administrator-controlled executable and a trusted tool search path.

### Verify, Upgrade, and Uninstall

Verify from a neutral directory outside the repository (`/tmp`):

```bash
(
  cd /tmp &&
    command -v immut &&
    stat -c '%a %u:%g %n' "$(command -v immut)" "$(realpath -- "$(man -w immut)")" &&
    immut --help >/dev/null &&
    printf 'OK\n'
)
```

Expected modes and owner: `755 0:0 /usr/local/bin/immut` and `644 0:0 /usr/local/share/man/man1/immut.1` (system-wide), or `700 <uid>:<gid> $HOME/.local/bin/immut` and `600 <uid>:<gid> $HOME/.local/share/man/man1/immut.1` (user-only).

To upgrade after updating the repository, re-run the matching `install` block above. To uninstall strictly the installed executable and manual (never removing shared parent directories):

```bash
# System-wide uninstall (requires sudo)
sudo rm -f -- /usr/local/bin/immut /usr/local/share/man/man1/immut.1

# User-only uninstall
rm -f -- "$HOME/.local/bin/immut" "$HOME/.local/share/man/man1/immut.1"
```

Confirm removal from `/tmp`: `(cd /tmp && ! command -v immut && ! man -w immut >/dev/null 2>&1)`.

## Usage

Run `./immut.sh` from the repository or use `immut` when installed on `PATH`. Supply exactly one nonempty path for an action. Inspect the target before making changes.

```bash
./immut.sh status /path/to/target
./immut.sh status -- -example
immut --help
immut
```

For a trusted, idle target without nested mounts, choose one of the following actions. With the system-wide installation, this sets `i` on the target and its descendants, including hidden entries.

```bash
sudo /usr/local/bin/immut lock /path/to/target
```

To clear `i` across the same scope, use `unlock`.

```bash
sudo /usr/local/bin/immut unlock /path/to/target
```

Each complete result prints one line to stdout. These three examples show separate observations of five objects, counting the target itself once.

```text
lock (locked=5 unlocked=0)
unlock (locked=0 unlocked=5)
partial (locked=2 unlocked=3)
```

**Migrating from 1.0 to 2.0.** All actions now use the `status` format. Check the exit code first. Replace parsing of per-type counts, `result:`, `modified=`, and failure breakdowns with the two observed counts. Their sum gives the total inspected. Neither count measures how many objects changed. Native recursion provides no children-first ordering guarantee.

Only the selected `PATH` and its descendants are affected. Ancestors and siblings remain untouched. Changing inode attributes may update inode change time (`ctime`) while preserving content and modification time (`mtime`).

## CLI Reference

```text
immut <lock|unlock|status> [--] PATH
./immut.sh <lock|unlock|status> [--] PATH
```

### Commands

| Command | Root required | Immutable flag (`i`) | Owners, modes, ACLs, other flags | Scope |
| --- | --- | --- | --- | --- |
| `lock` | Yes | Set (`+i`) | Preserved | `PATH` and descendants (rejects `/` and hard links) |
| `unlock` | Yes | Clear (`-i`) | Preserved (including `a`) | `PATH` and descendants (rejects `/` and hard links) |
| `status` | No | Read-only | Unchanged | `PATH` and descendants; buffered verdict |

### Options and Help Routes

- Use `-h` or `--help` alone or immediately after a command, without a path. Help goes to stdout and exits `0` without checking privileges or external commands.
- Running `immut` with zero arguments prints the brand banner, purpose, synopsis, and help hint to stdout and exits `0`.
- `--` terminates option parsing so any following argument is treated strictly as `PATH`.

### Exit Status

| Code | Meaning |
| --- | --- |
| `0` | Complete `status` (including `partial`), verified change, already matching state, banner, or help |
| `1` | Missing root privileges, `chattr` failure, wrong final state, failed final inspection, or a changed object count |
| `2` | Invalid arguments or missing command required for this action |
| `3` | Invalid target, incomplete `status`, or failed preflight. No change attempted |

Errors produce diagnostics on stderr. On failure, stdout stays empty unless the final scan completed with the original total. In that case, the observed state prints even if `chattr` failed and all flags match. Always treat a nonzero exit as failure.

## Security Model

### Enforced Guarantees

- The script only invokes `chattr` when its effective UID is `0`. It never elevates privileges or reads `SUDO_*` identity variables.
- The script checks each supplied path component for symlinks before resolving the existing target with `realpath -e`. A trailing slash or later `..` cannot hide a symlink.
- **Object allowlist:** Only regular files and directories are accepted; symlinks, FIFOs, sockets, and device nodes are rejected. Mutations also reject regular files with link count greater than `1` (preventing side effects through hard-link aliases) and `/`.
- If every object already matches, the initial scan suffices and the script skips `chattr`. After an attempted change, success requires a zero exit from `chattr`, the same object count, and the requested state everywhere.

### Operating Boundaries and Recovery

> **Important.** Run `immut` only from an administrator-trusted session on a trusted, idle tree with no open writers, concurrent filesystem changes, or nested mounts.

- Matching totals cannot detect replacement of one object by another. Changes can be partial, with no automatic retry or rollback. Stop on failure, resolve the cause, and inspect with `status` before retrying. To restore a mixed starting state, record each object's original flag beforehand. The opposite command applies one state to the entire tree.
- In a linked Git worktree or submodule, `.git` can be a pointer file. Selecting it covers only that file. The script never follows the Git pointer. Local clones can share hard-linked objects, which `status` accepts but both changes reject.
- **No mount boundary:** Traversal does not restrict nested mounts inside `PATH`. Keep nested mount points out of the target tree.
- **Ancestors and privileges:** Ancestor directories remain mutable, so renaming an ancestor can change the target's absolute path. Privileged processes holding `CAP_LINUX_IMMUTABLE` (including `root`) can remove the immutable flag, and existing open writable file descriptors may continue writing until closed as documented in [`chattr(1)`](https://man7.org/linux/man-pages/man1/chattr.1.html).
- **Pre-existing restrictions:** Unlocking removes only the `i` flag; pre-existing permissions, ACLs, append-only flags (`a`), or read-only mounts remain in effect.

## Verification

Check the script with Bash and ShellCheck, then render the manual with groff. Expect all three checks to exit `0` without diagnostics.

```bash
bash -n immut.sh
shellcheck immut.sh
groff -ww -T utf8 -man man/immut.1
```

## Project Layout and References

| Path | Responsibility |
| --- | --- |
| `immut.sh` | Standalone Bash executable implementing `lock`, `unlock`, and `status` (installed as `immut`) |
| [`man/immut.1`](man/immut.1) | Section 1 manual installed alongside the executable |
| `README.md` | Project overview, usage, CLI contract, and security boundaries |
| `LICENSE` | Controlling MIT license text |
| `.gitignore` | Excludes local review artifacts and temporary scratch directories |

### Primary Manuals

- [`chattr(1)` — Change file attributes on a Linux file system](https://man7.org/linux/man-pages/man1/chattr.1.html)
- [`lsattr(1)` — List file attributes on a Linux second extended file system](https://man7.org/linux/man-pages/man1/lsattr.1.html)
- [`FS_IOC_SETFLAGS(2const)` — Inode flag ioctl operations](https://man7.org/linux/man-pages/man2/FS_IOC_SETFLAGS.2const.html)

### Support and Security Reporting

- **Maintainer:** Carlos HRG ([SYSETUP.COM](https://sysetup.com)).
- **Issues:** Report defects or questions through [GitHub Issues](https://github.com/sysetup/immut/issues).
- **Security reports:** No `SECURITY.md` or dedicated private security reporting address is currently published in this repository; avoid posting sensitive exploit details in public issues until a private security channel is configured.

## License

Licensed under the MIT License. See [LICENSE](LICENSE) for full terms.
