# Modernize ansible-role-openssh

**Status:** Implemented in <https://github.com/michaelrigart/ansible-role-openssh/pull/1>
**Sign-off:** Michael, 2026-12-24: "I follow your recommendations"
**Size:** about 170 lines of non-test code (added plus deleted) over `defaults/`, `handlers/`,
`meta/`, `tasks/`, `templates/` and one workflow; about 150 lines of tests. Based on a prototype of
the handler and the config checks, and on the current files, which total 190 lines.

## Summary

- **Goal.** The role installs and configures OpenSSH correctly on Ubuntu 24.04 and Debian 13 with
  ansible 14.2 / ansible-core 2.21, with the same public variables.
- **Done when.** It converges and is idempotent on both systems, a port change takes effect, a bad
  setting is refused, syntax check and lint are clean, and CI checks all of it on every PR.
- **Your choices, as answered on 2026-12-24.** Repair the defaults, no hardening. Idle sessions end
  after 29 minutes again. Both config files are checked before they are written. CI also runs the
  role on both systems. The pinned CI dependencies.
- **New since your answers.** The CI run needs two base images, `ubuntu:24.04` and `debian:13`.

## Mandate

- **Goal.** Bring this role up to date with ansible 14.2 / ansible-core 2.21 so that it is correct
  on Ubuntu 24.04 and Debian 13, keeping its public variables and its behaviour except where the
  current systems force a change.
- **Done when.**
  1. On clean Ubuntu 24.04 and Debian 13 systems with systemd, the role with its default variables
     installs OpenSSH, both config files pass OpenSSH's own check without a warning, port 22
     answers, and a second run changes nothing.
  2. Changing `Port` in `openssh_server_settings` moves the running server to the new port on both.
  3. A server config that `sshd -t` rejects, a missing host key included, and a client config that
     `ssh -G` rejects each fail the run and leave the file on disk unchanged.
  4. `ansible-playbook --syntax-check` and `ansible-lint` pass, and neither they nor the runs in 1
     print an Ansible deprecation warning (`[DEPRECATION WARNING]`).
  5. A GitHub Actions workflow runs 1 to 4 on every PR and is green on this one.
  6. The README names the supported systems and every changed default.
- **May touch.** Only the repository `michaelrigart/ansible-role-openssh`, branch `feat/modernize`.
  Not `master`, not the sibling roles, no forge settings, no Galaxy release.
- **Increments.** One.
- **Dependencies.** For tests and CI only; the role itself needs none. Each was looked up at its
  registry and is the intended package.
  - `ansible` 14.2.0, <https://pypi.org/project/ansible/14.2.0/> (2026-07-14)
  - `ansible-lint` 26.11.1, <https://pypi.org/project/ansible-lint/26.11.1/> (2026-11-25)
  - `actions/checkout` v7.0.1, <https://github.com/actions/checkout> (2026-07-20), pinned to commit
    `3d3c42e5aac5ba805825da76410c181273ba90b1`
  - `actions/setup-python` v7.1.0, <https://github.com/actions/setup-python> (2026-10-22), pinned to
    commit `6d4fd22b20465ccc0f7354476588e8df7c9ca0e0`
  - Docker official images `ubuntu:24.04` and `debian:13`, <https://hub.docker.com/_/ubuntu> and
    <https://hub.docker.com/_/debian>, by release tag so that CI tests the current packages
- **Pre-authorised actions.** None. The run needs no action from the stops list.
- **Decisions I expect to make without you.**
  1. A default turns out to behave differently on one of the two systems: I keep the value that
     matches the old behaviour on both, and list it in the README.
  2. The test containers behave differently on GitHub's runners than locally: I change the test
     setup, never the role, and drop no check. If one cannot run there, I say so in the PR.
  3. A lint rule conflicts with a name others may use (such as the handler name): I keep the name
     working and suppress that one rule on that one line if there is no other way.
  4. A pinned version turns out not to work: the pins stay as signed. I fix the role or the tests,
     and if that is not possible I park it for you.

## What is wrong today

Measured on 2026-12-24 in containers with systemd (OpenSSH 9.6p1 on Ubuntu 24.04, 10.0p1 on Debian
13) with ansible-core 2.21.3.

| Finding | Effect |
|---|---|
| `ssh_config.j2` calls `iteritems()` | The run fails at the client config; the server is never configured |
| Client defaults: `hmac-ripemd160` in `MACs`, and `PermitLocalCommand:` with a colon | OpenSSH rejects the file, so every `ssh` command on the host would fail |
| `restart ssh` restarts only `ssh.service` | Ubuntu 24.04 listens through `ssh.socket`: without a systemd reload the old port stays open and the new one does not |
| `ClientAliveCountMax 0` | Since OpenSSH 8.2 it no longer ends idle sessions |
| Seven server and three client defaults are unknown to OpenSSH | A warning for each at every start or `ssh` command |
| `ansible-lint` | 19 failures |
| `tests/test.yml` uses `../../ansible-role-openssh` | It only tests this checkout when the folder has exactly that name |

The role parses, so the syntax check alone finds none of the first five.

## Design

### Tasks and templates

- One `apt` task takes both packages as a list, with a cache refresh as today.
- Fully qualified module names, quoted modes, `true`/`false`. The tags `package` and
  `configuration` stay. File paths, owners and modes stay.
- `ssh_config.j2` uses `items()` and no longer HTML-escapes the host pattern.
- Both template tasks check the new file before it replaces the old one:
  - **Server:** `sshd -t -f`, the check that systemd runs before it starts the server. It also loads
    the host keys, so a config that parses but cannot start is refused. It needs `/run/sshd`, which
    is missing on Ubuntu 24.04 while the socket-activated server is not running, so the check
    creates that directory first, with the owner and mode systemd gives it.
  - **Client:** `ssh -G -F` for `localhost`. It refuses unknown options and values that OpenSSH
    rejects while reading the file, in every `Host` block. It does not see a value that only fails
    when connecting to one host, such as a bad `%` token in `HostName`; that breaks only that host.

### Restart

The handler looks up whether `ssh.socket` is active, without changing anything, and then restarts
one unit in one task, together with the systemd reload: `ssh.socket` when it is active, otherwise
`ssh.service`. It must stay one task: after the reload the changed socket has no open port until
its restart, so with two tasks a run that opens a new connection per task would lock itself out.
Restarting the socket also restarts a running `ssh.service`. Open sessions survive on both systems.

The handler still answers to `notify: restart ssh`. The role now requires systemd on the host, which
both supported systems use.

### Defaults

The variables keep their names and their shape. Settings a playbook overrides are used as given; one
that OpenSSH rejects now fails the run. Changed defaults:

| Where | Change | Why |
|---|---|---|
| Server | Removed: `Protocol`, `UsePrivilegeSeparation`, `KeyRegenerationInterval`, `ServerKeyBits`, `RSAAuthentication`, `RhostsRSAAuthentication`, `KerberosGetAFSToken`, `UseLogin` | OpenSSH ignores them or warns |
| Server | `ClientAliveInterval 1750` and `ClientAliveCountMax 0` become `ChannelTimeout session:*=1750` and `UnusedConnectionTimeout 1750` | Restores the idle cutoff |
| Client | Removed: `Protocol`, `RhostsRSAAuthentication`, `RSAAuthentication`, `Cipher`, `CompressionLevel`, `UsePrivilegedPort` | OpenSSH ignores them or warns |
| Client | Removed: `MACs` | It only allowed outdated algorithms, one of which no longer exists; OpenSSH's own list applies |
| Client | Removed: the second `ConnectTimeout` (30) and `StrictHostKeyChecking` | The first value always won; the effective settings do not change |
| Client | `PermitLocalCommand: no` becomes `PermitLocalCommand no` | Typo that OpenSSH rejects |
| Both | `ChallengeResponseAuthentication` becomes `KbdInteractiveAuthentication` | Current name of the same option, same value |

Apart from the idle cutoff, the server's effective settings (`sshd -G`) are the same before and
after on both systems. `PermitRootLogin yes`, `PasswordAuthentication no` and the rest stay.

**The idle cutoff.** After 1750 seconds without traffic in a session it is closed, and a connection
without open sessions or forwards is closed after the same time. The client exits with 255, so a
script sees a failure. As before OpenSSH 8.2, a command that prints nothing for 29 minutes is cut
off. One difference: a forward in use keeps the connection open, but no longer an idle shell beside
it. `ChannelTimeout *` was rejected because it also cuts idle forwards in an active connection.

### Metadata and README

- `meta/main.yml`: `galaxy_tags` instead of `categories`, `min_ansible_version: "2.21"`, platforms
  Ubuntu `noble` and Debian `trixie`. The Galaxy name does not change.
- The README gets the supported systems, the requirements, the variables with an example, the
  changed defaults above, and how to run the tests.

### Tests and CI

- `tests/test.yml` finds the role relative to itself, so it works from any checkout folder.
- A script in `tests/` takes a base image, starts a container with systemd, without OpenSSH and with
  service starts allowed as on a real host, and runs against it: the defaults, the same again (no
  change allowed), a port change, and the refused configs of check 3 below. It fails on any
  `[DEPRECATION WARNING]` and removes its container at the end. Python's
  `CryptographyDeprecationWarning` about DSA does not count: ansible-core itself causes it with the
  newest `cryptography` library, whatever the role does.
- Ansible runs outside the container and connects through Docker, so the tests do not depend on the
  SSH server they reconfigure. The `ansible` package already contains that connection plugin.
- `.github/workflows/ci.yml` runs on every pull request and on pushes to `master`, with read-only
  permissions and no secrets: one job for syntax check and lint, one per system for the script.
- Versions are pinned in `tests/requirements.txt` and, for the actions, by commit in the workflow.

## Acceptance checks

Each is run locally and in CI, and each new check is seen failing once with its fix reverted.

1. Defaults, both systems: second run `changed=0`; `sshd -G` and `ssh -G` exit 0 without
   "deprecated", "unsupported" or "bad"; port 22 answers with a host key.
2. Port change to 2222, both systems: 2222 answers and 22 does not. On Ubuntu 24.04 this runs with
   `ssh.service` stopped and with it running.
3. Three refused configs: an unknown server setting, a server config whose only `HostKey` does not
   exist, and an unknown client setting. Each time the task fails, the file's checksum is unchanged
   and the server still answers. On Ubuntu 24.04 a valid config is also accepted while `/run/sshd`
   does not exist.
4. The effective idle settings are 1750 seconds. The cutoff itself was measured with 4 seconds
   during design and is not repeated in CI.

## Risks

- **Lockout.** A wrong server config or restart can cut off a host. What is tested is listed under
  Acceptance checks, and nothing more. In particular, no test watches for a gap during the restart;
  using one task is what avoids it. The README names what the role cannot prevent: a new `Port` that
  another process already uses, a `Port` that the inventory or the firewall does not follow, and a
  valid config that shuts you out, such as an `AllowUsers` without your user. Open sessions survive
  a restart, so keep one open while changing these.
- **Idle cutoff returns** on hosts that have run without it since OpenSSH 8.2. The README names it
  and how to turn it off.
- **Older systems.** Ubuntu 22.04 and Debian 12 are no longer listed and are not tested. On Ubuntu
  22.04 the default server config is refused, because its OpenSSH does not know `ChannelTimeout`
  (added in 9.2); the server config there stays untouched.

## Rejected

- **Molecule** for the test runs: another dependency for what one short script does.
- **Drop-in files in `sshd_config.d`:** the role has always owned the whole file, and the first
  value wins in OpenSSH, so a mix would change the behaviour. Files there stay ignored, as today.
- **`sshd -G` for the server check:** it accepts a config without a usable host key.
- **Hardening the defaults:** your choice on 2026-12-24.

## Decisions made without you

1. **The role stops when a config file is a symlink.**
   - *What came up.* When the destination is a symlink, Ansible's `template` module replaces the
     link with an empty file before it runs the check. A refused config then leaves an empty
     `sshd_config`, against done-when 3, and the next restart could lock you out. Reproduced on
     Debian 13.
   - *Options.* (a) Stop before changing anything, with a message that names the file. (b) Write
     through the link (`follow: true`): an accepted config could then overwrite any file the link
     points to, as root, and a link to a missing file is still replaced by an empty one. (c) Leave
     it and name the exception in the README.
   - *Taken.* (a), for both config files, before either is written. The cost: on a host where one of
     them is a symlink the role now fails until you replace the link with a regular file. The old
     role replaced the link by itself with Ansible 2.4 or newer, so hosts it configured that way
     have regular files. The README says so, and the test script runs the role once with both files
     as symlinks and requires that it names both and changes neither link nor content.
   - *To reverse.* Remove the task `Refuse symlinked config files` in `tasks/main.yml`, the symlink
     scenario in `tests/run.sh` and the README paragraph on symlinks. `Look up the config files`
     stays, because decision 3 uses it, and gets `follow: true`: without it, decision 3 restores a
     symlinked file with the mode of the link, 0777.
2. **The role refuses an `openssh_config_path` that ends in `sshd_config` or contains `$`.**
   - *What came up.* With `openssh_config_path` set to the server config, the client config replaces
     the server config, and a server config that is refused afterwards does not repair it. That is
     against done-when 3.
   - *Options.* (a) Refuse the file name, and `$`. (b) Compare the path as text, which misses other
     spellings. (c) Compare device and inode, which misses a missing file and refuses harmless hard
     links. (d) Only a rule in the README, which leaves done-when 3 open.
   - *Taken.* (a), before either file is written. Decision 1 already refuses a symlinked file, so
     every remaining path to the server config ends in that name, whatever its spelling and whether
     or not the file exists. Ansible expands `$VARIABLE` in a path on the host, which could hide the
     name, so `$` is refused as well; its only other expansion, a leading `~`, cannot. The cost: a
     client config that is named `sshd_config` in another directory, or whose path uses an
     environment variable, is refused too. The README says so.
   - *Check.* `tests/run.sh` runs the role with `openssh_config_path` set to
     `/etc/ssh/./sshd_config` and to `/etc/ssh/$NAME`: both fail and the server config's checksum
     is unchanged.
   - *To reverse.* Remove the task `Refuse the server config as client config` in `tasks/main.yml`,
     its scenario in `tests/run.sh` and the sentence in the README's variable table.
3. **The role also checks the installed files, on every run, and puts the old ones back.**
   - *What came up.* The check before the write sees a copy at another path, and Ansible skips it
     when the content did not change. Reproduced on both systems: a host key that has disappeared is
     not noticed when the settings are the same, a server config that includes itself passes and
     then does not start, and a client `Include ~/...` passes although OpenSSH refuses `~` in the
     system-wide file. All three are against done-when 3.
   - *Options.* (a) After both files are written, let OpenSSH read them in place, on every run, and
     restore the previous files when it refuses. (b) The same without restoring: the run fails, but
     the bad file stays for the next restart. (c) Refuse such `Include` lines by their text, which
     misses wildcards and nested files. (d) Check in a mount namespace, where the new file already
     has its final path; that fails in containers without that privilege.
   - *Taken.* (a). The check before the write stays, so common mistakes never reach the disk. In
     place run `sshd -t`, `ssh -G -F` on `openssh_config_path`, and `ssh -G` without `-F`, which
     reads the system-wide file by its own rules. The last one runs as the user `nobody`, because
     root's own `~/.ssh/config` must not decide it. When any step fails, both files get their
     previous content, owner, group and mode, a file that did not exist is removed, and the run
     fails. The restart is requested only after all checks passed, so `--force-handlers` cannot
     restart into a refused config either. This also covers a relative client `Include`, so the
     README no longer names it as a limit. The configuration tasks and both handlers override
     `ignore_errors` and `ignore_unreachable` of the play: with either, Ansible skips the restore
     and still restarts, or reports a failed restart as success while no port answers. The restart
     is also requested when `ssh.service` or `ssh.socket` is in the state `failed` and neither is
     active. Otherwise a second run after a failed restart finds nothing changed and reports success
     while the server is down. A server that someone stopped is `inactive`, not `failed`, and as
     before only a run that changes the server config starts it.
   - *Cost.* About 85 lines in `tasks/` and `handlers/`, which brings the total to about 255 against
     the 170 estimated. A host whose OpenSSH config is already broken now fails on every run until
     it is repaired. A play that ignores errors now stops when the role refuses a config or cannot
     restart OpenSSH. If the connection drops between the write and the check, a file that only
     fails in place stays; the next run then fails and names the cause.
   - *Checks.* `tests/run.sh` covers each of the three cases, a custom client path that includes
     itself, one with its own owner, group and mode, a client config that did not exist before, a
     refused config under `ignore_errors`, and the lost host key once with nothing changed and once
     with a changed mode and forced handlers. Each run fails, the files are as before, and the
     server still answers. After the lost key it answers once the key is back: OpenSSH on Ubuntu
     24.04 reads the key again for every connection, so without it even a running server refuses
     them. A restart that fails because the new port is taken also fails the run under
     `ignore_errors`, and the same settings bring the server up once the port is free. With
     unchanged settings a stopped server stays stopped. A dropped connection is not simulated.
   - *To reverse.* In `tasks/main.yml`, remove `Read the current config files`, `Check the installed
     config files`, the `rescue` section, `Look up the OpenSSH units`, `Request a restart of OpenSSH
     when needed` and the `ignore_errors` and `ignore_unreachable` lines, and move the `notify` back
     to `Configure OpenSSH server`. Remove the same two lines from both handlers. In `tests/`,
     remove the four scenarios for this decision and `play_ignores_errors`, and expect `changed=2`
     again in check mode. Undo the README paragraphs on the checks.
