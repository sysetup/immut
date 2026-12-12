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
- **Verified depth-first traversal:** Pre-checks attribute readability across the entire tree, mutates children before parent directories (`find -P -depth`), and confirms the resulting state with `lsattr` on every object.
- **Unprivileged read-only inspection:** Runs `status` without root privileges and buffers output until the entire tree is inspected, preventing misleading partial verdicts.
- **Safe path handling:** Streams paths using NUL delimiters and sentinel-safe canonicalization so hidden files, spaces, trailing newlines, and option-like names (via `--`) are handled cleanly.

## Prerequisites

- **Operating system:** GNU/Linux with standard GNU userland (for example, Debian, Ubuntu, RHEL/Rocky/Alma, or Arch; tested on Debian stable). Not portable to macOS, BSD, Alpine/BusyBox, or Windows.
- **Shell and utilities:** GNU Bash 4+ at `/bin/bash`, GNU coreutils (`realpath`, `install`), GNU findutils (`find`), and e2fsprogs (`chattr`, `lsattr`).
- **Filesystem:** A local filesystem with immutable inode attribute support (for example, `ext4`, `xfs`, or `btrfs`).
- **Privileges:** Effective UID `0` (via `sudo` or a root shell) for `lock`, `unlock`, and system-wide installation; ordinary read/search permissions suffice for `status` and user-only installation.

## Installation

Install `immut` from a local clone of this repository by copying `immut.sh` into a standard `PATH` directory. The script never self-installs or edits shell startup files.

### Preflight

Before installing, check for existing command collisions and confirm no OS package owns the target path:

```bash
command -v immut || true
test ! -e /usr/local/bin/immut
dpkg -S /usr/local/bin/immut 2>/dev/null || rpm -qf /usr/local/bin/immut 2>/dev/null || true
```

### System-wide (Recommended)

Installs an immutable `root:root` (`0755`) copy at `/usr/local/bin/immut` for all host users. This path is inside default `sudo` `secure_path`, allowing `sudo immut` directly and preventing unprivileged modification before privilege elevation. Requires `sudo`:

```bash
sudo install -d -m 0755 /usr/local/bin &&
  sudo install -m 0755 ./immut.sh /usr/local/bin/immut
```

### User-only (Alternative)

Installs a private `$USER` (`0700`) copy at `$HOME/.local/bin/immut` without `sudo`:

```bash
install -d -m 0700 "$HOME/.local/bin" &&
  install -m 0700 ./immut.sh "$HOME/.local/bin/immut"
```

- **PATH setup:** If `$HOME/.local/bin` is not in `$PATH`, add `export PATH="$HOME/.local/bin:$PATH"` manually to your shell profile (not modified automatically).
- **`sudo` caveat:** Standard `sudo` `secure_path` excludes `$HOME/.local/bin`. Under user-only installs, run `lock`/`unlock` with the explicit path (`sudo "$HOME/.local/bin/immut" lock /path/to/target`), noting that executing a user-writable script under `sudo` widens the local trust boundary compared to `/usr/local/bin/immut`.

### Verify, Upgrade, and Uninstall

Verify from a neutral directory outside the repository (`/tmp`):

```bash
(
  cd /tmp &&
    command -v immut &&
    stat -c '%a %u:%g %n' "$(command -v immut)" &&
    immut --help >/dev/null &&
    printf 'OK\n'
)
```

Expected mode and owner: `755 0:0 /usr/local/bin/immut` (system-wide) or `700 <uid>:<gid> $HOME/.local/bin/immut` (user-only).

To upgrade after updating the repository, re-run the matching `install` command above. To uninstall strictly the installed executable (never removing parent `bin` directories):

```bash
# System-wide uninstall (requires sudo)
sudo rm -f -- /usr/local/bin/immut

# User-only uninstall
rm -f -- "$HOME/.local/bin/immut"
```

Confirm removal from `/tmp`: `(cd /tmp && ! command -v immut)`.

## Usage

After installing `immut` on `PATH` (or substitute `./immut.sh` when running directly from a clone):

```bash
# Inspect immutability state (no root required)
immut status /path/to/target

# Apply immutable protection recursively (root required)
sudo immut lock /path/to/target

# Remove immutable protection recursively (root required)
sudo immut unlock /path/to/target

# Handle paths starting with a hyphen
immut status -- -example-dir

# Show CLI help or zero-argument banner (no root or action tools required)
immut --help
immut
```

Expected output format (varies by command, target state, and object count):

```text
# lock
locked (dirs=2 files=10)
unlocked (dirs=0 files=0)
result: all objects locked successfully (total=12 modified=12 failed=0)

# unlock
unlocked (dirs=2 files=10)
locked (dirs=0 files=0)
result: all objects unlocked successfully (total=12 modified=12 failed=0)

# partial failure example (exit 1)
unlocked (dirs=2 files=9)
locked (dirs=0 files=1)
result: not all objects were unlocked (total=12 modified=11 failed=1 failed_dirs=0 failed_files=1)

# status
lock (locked=12 unlocked=0)
unlock (locked=0 unlocked=12)
partial (locked=5 unlocked=7)
```

Only the selected `PATH` and its descendants are affected. Ancestors and siblings remain untouched. Changing inode attributes may update inode change time (`ctime`) while preserving content and modification time (`mtime`).

## CLI Reference

### Commands

| Command | Root required | Immutable flag (`i`) | Owners, modes, ACLs, other flags | Scope |
| --- | --- | --- | --- | --- |
| `lock` | Yes | Set (`+i`) | Preserved | `PATH` and descendants (rejects `/` and hard links) |
| `unlock` | Yes | Clear (`-i`) | Preserved (including `a`) | `PATH` and descendants (rejects `/` and hard links) |
| `status` | No | Read-only | Unchanged | `PATH` and descendants; buffered verdict |

### Options and Help Routes

- `-h`, `--help`, and `<command> --help` print usage to stdout and exit `0` without checking root privileges or external commands.
- Running `immut` with zero arguments prints the brand banner, purpose, synopsis, and help hint to stdout and exits `0`.
- `--` terminates option parsing so any following argument is treated strictly as `PATH`.

### Exit Status

| Code | Meaning |
| --- | --- |
| `0` | Success, zero-argument banner, or help output |
| `1` | Missing root privileges for `lock`/`unlock`, or failure while changing/verifying attributes |
| `2` | Invalid CLI usage or missing required command (`find`, `lsattr`, `realpath`, or `chattr`) |
| `3` | Invalid or missing target, symlink/special/hard-linked object rejection, or inspection failure |

## Security Model

### Enforced Guarantees

- **Strict mutation gate:** Only effective UID `0` can invoke `chattr`; `immut` never elevates privileges or reads `SUDO_*` identity variables.
- **Canonical path boundary:** `realpath -e` and `realpath -es` must match identically, rejecting symlink targets and symlinked path prefixes.
- **Object allowlist:** Only regular files and directories are accepted; symlinks, FIFOs, sockets, and device nodes are rejected. Mutations also reject regular files with link count greater than `1` (preventing side effects through hard-link aliases) and `/`.
- **Idempotent repeated calls:** Re-running `lock` never clears protection; re-running `unlock` on an already unlocked tree succeeds cleanly.

### Operating Boundaries and Recovery

> [!IMPORTANT]
> Run `immut` only from an administrator-trusted session on a trusted, quiescent tree with no open writers, concurrent filesystem changes, or nested mounts.

- **No in-code transaction or rollback:** Separate validation and mutation walks cannot prevent concurrent path replacement by an active writer, and a mid-walk failure may leave partial changes. Inspect the error, resolve the cause, and rerun the intended command.
- **No mount boundary:** Traversal does not restrict nested mounts inside `PATH`. Keep nested mount points out of the target tree.
- **Ancestors and privileges:** Ancestor directories remain mutable, so renaming an ancestor can change the target's absolute path. Privileged processes holding `CAP_LINUX_IMMUTABLE` (including `root`) can remove the immutable flag, and existing open writable file descriptors may continue writing until closed as documented in [`chattr(1)`](https://man7.org/linux/man-pages/man1/chattr.1.html).
- **Pre-existing restrictions:** Unlocking removes only the `i` flag; pre-existing permissions, ACLs, append-only flags (`a`), or read-only mounts remain in effect.

## Verification

Validate syntax and static analysis locally without mutating any target:

```bash
bash -n immut.sh
shellcheck immut.sh
```

## Project Layout and References

| Path | Responsibility |
| --- | --- |
| `immut.sh` | Standalone Bash executable implementing `lock`, `unlock`, and `status` (installed as `immut`) |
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
