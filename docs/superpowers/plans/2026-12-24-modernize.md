# Modernize ansible-role-openssh Implementation Plan

> **For agentic workers:** Run under the `plan-run` skill. Steps use checkbox (`- [ ]`) syntax.

**Status:** Implemented in
<https://github.com/michaelrigart/ansible-role-openssh/pull/1>. Completed; do not run it again.

**Goal:** The role installs and configures OpenSSH correctly on Ubuntu 24.04 and Debian 13 with
ansible 14.2 / ansible-core 2.21, and CI proves it on every PR.

**Architecture:** The role keeps its shape: one tasks file, two templates, one public handler name.
A shell script runs the role from outside against a systemd container and checks the result; a
second script runs syntax check and lint. The workflow only calls these two scripts.

**Tech Stack:** Ansible, bash, Docker, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-24-modernize-design.md`

## Global Constraints

- Public variables keep name and shape: `openssh_config_path`, `openssh_client_settings` (dict of
  host pattern to list), `openssh_server_settings` (list). Tags `package` and `configuration` stay.
- `notify: restart ssh` keeps working for other roles.
- Supported: Ubuntu 24.04 (`noble`) and Debian 13 (`trixie`), systemd only.
- Dependencies exactly as in the mandate: `ansible==14.2.0`, `ansible-lint==26.11.1`,
  `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1` (v7.0.1),
  `actions/setup-python@6d4fd22b20465ccc0f7354476588e8df7c9ca0e0` (v7.1.0), images `ubuntu:24.04`
  and `debian:13`. Nothing else.
- No explanatory comments, no licence headers. A `noqa` names its rule.
- Push only `git push origin feat/modernize`.

## Review Focus

1. A playbook that still sets an option OpenSSH ignores with a warning (`UseLogin no`): the run
   succeeds. Tested in Task 1, scenario 3.
2. Several `Host` blocks: the first match wins, in the order written. Tested in Task 1, scenario 5.
3. `--check` on a configured host with a pending change: succeeds and changes nothing. Tested in
   Task 1, scenario 4.
4. The host answers on the new port, but another run or a reboot follows: the socket and the service
   must both be healthy after the restart, not only reachable. Tested in Task 1, scenario 3.
5. A refused config must fail because of the check, not for another reason. Tested in Task 1,
   scenario 6.

---

### Task 1: Test scripts, failing against today's role

**Depends on:** none

**Files:**
- Create: `tests/requirements.txt`, `tests/lint.sh`, `tests/run.sh`, `tests/container/Dockerfile`
- Modify: `tests/test.yml`

**Interfaces:**
- Produces: `tests/lint.sh` (no arguments) and `tests/run.sh <base image>`; both exit non-zero on
  the first failed check and name it on stderr. Both need `ansible-playbook` on `PATH`, `lint.sh`
  also `ansible-lint`, `run.sh` also `docker`.

- [x] **Step 1: `tests/requirements.txt`** with the two pinned packages.

- [x] **Step 2: `tests/test.yml`:** one named play on `hosts: all` that applies the role with
  `become: true` through `role: "{{ playbook_dir }}/.."  # noqa: role-name[path]`.

- [x] **Step 3: `tests/lint.sh`:** from the repository root, runs
  `ansible-playbook -i tests/inventory --syntax-check tests/test.yml` and `ansible-lint --offline`,
  shows their output, and fails when either fails or prints `[DEPRECATION WARNING]`.

- [x] **Step 4: `tests/container/Dockerfile`:** `ARG BASE`, `FROM ${BASE}`; installs `systemd`,
  `systemd-sysv`, `python3`, `python3-apt` and `sudo`; removes `/usr/sbin/policy-rc.d` so that
  installing OpenSSH starts it as on a real host; `CMD ["/sbin/init"]`. OpenSSH is not installed.

- [x] **Step 5: `tests/run.sh`:** builds the image, starts one container (`--privileged
  --cgroupns=private --tmpfs /run --tmpfs /run/lock`, name with the process id), removes it in an
  `EXIT` trap, waits at most 60 seconds for systemd to report `running` or `degraded`, and applies
  `tests/test.yml` with `-i <name>, -c community.docker.docker`. A port "answers" when `ssh-keyscan`
  inside the container returns an `ed25519` key; "does not" covers `127.0.0.1` and `::1`. The
  expected activation is fixed per image and never read from the host: `ssh.socket` active for
  `ubuntu:24.04`, inactive for `debian:13`; any other image is an error. It is asserted after
  scenario 1 and after each move in scenario 3. Scenarios, in this order:

  1. Defaults. `sshd -G` and `ssh -G localhost` exit 0, and their stderr does not match
     `deprecated|unsupported|bad` (any case). `sshd -G` shows `channeltimeout session:*=1750` and
     `unusedconnectiontimeout 1750`. Port 22 answers.
  2. On `ubuntu:24.04`, stop `ssh.service` and require that `/run/sshd` is gone. The same again:
     the recap shows `changed=0`.
  3. On `ubuntu:24.04`, stop `ssh.service` in the same way. Then
     `openssh_server_settings: ["Port 2222", "UsePAM yes", "UseLogin no"]`: 2222 answers, 22 does
     not. Then, with the service now running, `["Port 22", "UsePAM yes"]`: 22 answers, 2222 does
     not. After each move `ssh.service` is active once the port has answered.
  4. `--check --diff` with `["Port 2222", "UsePAM yes"]`: succeeds, the output shows `+Port 2222`
     and a recap of `changed=3` (the server template, the restart request and the restart), 22 still
     answers, 2222 does not, and the server file's checksum is unchanged.
  5. `openssh_client_settings: {"example.com": ["Port 2200"], "\"quoted.example\"": ["Port 2250"],
     "*": ["Port 2300"]}`: `ssh -G` shows `port 2200` for `example.com`, `port 2250` for
     `quoted.example` and `port 2300` for `localhost`. Sorting would put `example.com` last, and the
     quotes only work when the template does not escape them.
  6. Refused, one run each: server `["Port 22", "Bogus yes"]`, server `["Port 22", "HostKey
     /nonexistent"]`, client `{"*": ["Bogus yes"]}`. Each run fails, its output contains `failed to
     validate`, the checksum of the file concerned is unchanged, the `InvocationID` of `ssh.service`
     and `ssh.socket` is unchanged, and port 22 answers.
  7. No run printed `[DEPRECATION WARNING]`.
  8. Added by decision 1 in the spec: both config files moved aside and replaced by symlinks to
     them. The run fails, names both files as symlinks, and leaves links and content unchanged.
  9. Added by decision 2, and run before scenario 8: `openssh_config_path` set to
     `/etc/ssh/./sshd_config`, then to `/etc/ssh/$NAME`. Each run fails, names
     `openssh_config_path`, and leaves the server config's checksum unchanged.
  10. Added by decision 3, and run after scenario 6 with its assertions, where owner, group and mode
      count as well. Only the in-place check refuses these:
      - server `["Include /etc/ssh/sshd_config"]`, once as is and once with `ignore_errors` set on
        the role by `play_ignores_errors` in `tests/test.yml`
      - client `{"*": ["Include ~/.ssh/other"]}`, and again with `ssh_config` moved away: the file
        is not created
      - `openssh_config_path: /etc/ssh/custom`, a valid file of root, with `{"*": ["Include
        /etc/ssh/custom"]}`
      - that path with the default client settings, now owned by `nobody:nogroup` with mode 0600,
        and the server settings of the first case
  11. Added by decision 3, after scenario 10: apply one `HostKey`, wait until port 22 answers, move
      that key away, and apply the same settings: the run fails. Set the server config's mode to 0600 and apply them again with
      forced handlers: the run fails, and the file and both `InvocationID`s are unchanged. Port 22
      answers once the key is back.
  12. Added by decision 3, after scenario 11: another process listens on 2223, on IPv4 and IPv6,
      because `sshd` starts when it can bind one of them. `["Port 2223", "UsePAM yes"]` with
      `play_ignores_errors`: the run fails at the restart. The port is freed and the same settings
      apply: 2223 answers.
  13. Added by decision 3, after scenario 12: with ssh stopped, the same settings apply and 2223
      does not answer. Then `["Port 22", "UsePAM yes"]` applies and 22 answers.

- [x] **Step 6: See both fail for the known reasons.**
  Run: `tests/lint.sh`. Expected: fails with the lint findings from the spec.
  Run: `tests/run.sh ubuntu:24.04` and `tests/run.sh debian:13`. Expected: both fail in scenario 1
  with `object of type 'dict' has no attribute 'iteritems'`.

- [x] **Step 7: Commit** `Add tests that run the role on Ubuntu 24.04 and Debian 13`, with trailer
  `Bug-introduced-by: 895222239f7b30c645225d717aff78df61b99c4f`: the first commit already holds
  `iteritems()`, the `PermitLocalCommand:` typo and the restart of the service only.

### Task 2: Make the role correct

**Depends on:** Task 1 (`tests/lint.sh`, `tests/run.sh`)

**Files:**
- Modify: `defaults/main.yml`, `handlers/main.yml`, `meta/main.yml`, `tasks/main.yml`,
  `templates/ssh_config.j2`, `templates/sshd_config.j2`

**Interfaces:**
- Consumes: the two test scripts.
- Produces: handler topic `restart ssh`; the changed defaults that Task 4 documents.

- [x] **Step 1: `templates/`:** `ssh_config.j2` loops over `openssh_client_settings.items()` and
  prints the pattern without the `e` filter; spacing `{{ param }}` in both.

- [x] **Step 2: `defaults/main.yml`:** exactly the changes in the spec's Defaults table. The two new
  server lines take the place of the two `ClientAlive` lines; every other line keeps its value and
  order. File ends with a newline.

- [x] **Step 3: `tasks/main.yml`:** three tasks, `Install server and client packages`, `Configure
  OpenSSH client`, `Configure OpenSSH server`, with `ansible.builtin.apt` (both packages as a list
  under `name`) and `ansible.builtin.template`, mode `"0644"`. Validation:

  ```yaml
  validate: ssh -G -F %s localhost
  validate: /bin/sh -c 'mkdir -p -m 0755 /run/sshd && exec /usr/sbin/sshd -t -f %s'
  ```

  Added by decision 1 in the spec, before the two template tasks and with the tag `configuration`:
  `Look up the config files` (`ansible.builtin.stat` on `openssh_config_path` and
  `/etc/ssh/sshd_config`) and `Refuse symlinked config files` (`ansible.builtin.assert`), whose
  message is `<path> is a symlink. Replace it with a regular file first.`

  Added by decision 2, before those two and with the same tag: `Refuse the server config as client
  config` (`ansible.builtin.assert`), with two conditions, `openssh_config_path | basename !=
  'sshd_config'` and `'$' not in openssh_config_path`, and a message that names
  `openssh_config_path`.

  Added by decision 3: `Read the current config files` (`ansible.builtin.slurp`, only files that
  exist), then the block `Write the config files` with both template tasks and `Check the installed
  config files` (`ansible.builtin.command`, never `changed`), which runs `ssh -G -F` on
  `openssh_config_path`, `/usr/sbin/runuser -u nobody -- ssh -G localhost` (the full path, because
  `su` on Debian leaves `/usr/sbin` out of `PATH`), and `sshd -t` with the same `mkdir`. Its
  `rescue` writes the previous content, owner, group and mode back, removes a file that did not
  exist, and ends in `ansible.builtin.fail`. The `notify` moves from the server template to the
  last of two tasks after it: `Look up the OpenSSH units` (`ssh.service` and `ssh.socket`, looked up
  as in the handler) and `Request a restart of OpenSSH when needed` (`ansible.builtin.debug`,
  `changed` when the server template changed, or when a unit is `failed` and none is `active`). All
  tasks with the tag `configuration` sit in one block, `Configure OpenSSH`, that carries the tag,
  `ignore_errors: false` and `ignore_unreachable: false`: when a play ignores either, Ansible skips
  a `rescue` and goes on. Both handlers carry the same two lines.

- [x] **Step 4: `handlers/main.yml`:** both handlers listen to `restart ssh`.

  ```yaml
  - name: Look up ssh socket activation
    ansible.builtin.systemd_service:
      name: ssh.socket
      state: started
    check_mode: true
    changed_when: false
    register: openssh_socket
    listen: restart ssh

  - name: Restart ssh
    ansible.builtin.systemd_service:
      name: "{{ 'ssh.socket' if openssh_socket.status.ActiveState == 'active' else 'ssh.service' }}"
      state: restarted
      daemon_reload: true
    listen: restart ssh
  ```

- [x] **Step 5: `meta/main.yml`:** `galaxy_tags` with the two current categories, no `categories`,
  `min_ansible_version: "2.21"`, platforms Ubuntu `noble` and Debian `trixie`. Author, description,
  company, licence and `dependencies` stay.

- [x] **Step 6: Run** `tests/lint.sh`, `tests/run.sh ubuntu:24.04` and `tests/run.sh debian:13`.
  Expected: all exit 0.

- [x] **Step 7: Revert check.** Apply each change below alone, see the named scenario fail, undo it.
  Those marked U only show on Ubuntu 24.04, D only on Debian 13. All run in scratch copies of the
  checkout.

  | Change | Must fail in |
  |---|---|
  | `UseLogin no` back in the server defaults | scenario 1, server warning |
  | `RSAAuthentication no` back in the client defaults | scenario 1, client warning |
  | `ChannelTimeout` line removed, the other timeout kept | scenario 1, `channeltimeout` |
  | `UnusedConnectionTimeout` line removed, the other kept | scenario 1, `unusedconnectiontimeout` |
  | A task that enables and starts `ssh.socket` instead of `ssh.service` (D) | scenario 1, activation |
  | A task that always reports a change | scenario 2 |
  | Handler restarts `ssh.service` without `daemon_reload` (U) | scenario 3 |
  | No restart at all (`notify` removed) | scenario 3 |
  | `mkdir` removed from the server check (U) | scenario 1 |
  | Lookup handler without `check_mode: true`, so it starts the socket (D) | scenario 1 |
  | Server template task with `check_mode: false` | scenario 4, checksum |
  | Server template task with `when: not ansible_check_mode` | scenario 4 |
  | Client settings sorted by pattern in the template | scenario 5, `example.com` |
  | Template renders only the first `Host` block | scenario 5, `localhost` |
  | Server validation removed | scenario 6, `Bogus` |
  | Server check with `sshd -G` instead of `sshd -t` | scenario 6, `HostKey` |
  | Client validation removed | scenario 6, client |
  | A task that reads the injected fact `ansible_distribution` | scenario 7 |
  | Symlink check removed | scenario 8 |
  | File name condition removed | scenario 9, `sshd_config` |
  | `$` condition removed | scenario 9, `$NAME` |
  | In-place server check removed | scenario 10, server |
  | `mkdir` removed from the in-place server check (U) | scenario 2 |
  | In-place client check without `-F` removed | scenario 10, `~/.ssh/other` |
  | In-place client check with `-F` removed | scenario 10, `/etc/ssh/custom` |
  | Previous files not put back | scenario 10, server |
  | Owner not put back | scenario 10, `/etc/ssh/custom` of `nobody` |
  | Group not put back | scenario 10, `/etc/ssh/custom` of `nobody` |
  | New file not removed | scenario 10, new client config |
  | In-place check only when a file changed | scenario 11, first run |
  | `notify` on the server template again | scenario 11, forced handlers |
  | Host pattern escaped with `e` again | scenario 5, `quoted.example` |
  | `ignore_errors: false` removed from the block | scenario 10, ignored errors |
  | `ignore_errors: false` removed from the restart handler | scenario 12 |
  | Restart requested only when the server config changed | scenario 12, port freed |
  | Restart requested whenever no unit is active | scenario 13 |

- [x] **Step 8: Commit** `Make the role work on current Ansible, Ubuntu and Debian`.

### Task 3: CI workflow

**Depends on:** Task 1 (`tests/lint.sh`, `tests/run.sh`, `tests/requirements.txt`)

**Files:**
- Create: `.github/workflows/ci.yml`

- [x] **Step 1: Write the workflow:** name `CI`; on `pull_request` and on `push` to `master`;
  `permissions: contents: read`; `runs-on: ubuntu-24.04`. Job `lint` runs `tests/lint.sh`. Job
  `converge`, with `fail-fast: false` over `["ubuntu:24.04", "debian:13"]`, runs `tests/run.sh` with
  that image. Both check out with `persist-credentials: false`, set up Python 3.13 and install
  `tests/requirements.txt`. Actions are pinned by commit with the version as a trailing comment.

- [x] **Step 2: Run** `tests/lint.sh`, which also lints the workflow file. Expected: exit 0. The
  workflow itself is proven by its first run on the PR.

- [x] **Step 3: Commit** `Run the checks on every pull request`.

### Task 4: README

**Depends on:** Task 2 (the final defaults)

**Files:**
- Modify: `README.md`

- [x] **Step 1: Rewrite the README** with these sections, keeping licence and author:
  - Requirements: Ubuntu 24.04 or Debian 13 with systemd; ansible-core 2.21.
  - Role Variables: the three variables, type, default, one example each. Both config files are
    replaced whole, and files in `sshd_config.d` are not read. A config that OpenSSH rejects fails
    the run and leaves the old file.
  - Changing the port or access: the four lockout points from the spec's Risks, and keep a session
    open.
  - Idle sessions: closed after 1750 seconds, also a command without output, exit code 255, and how
    to turn it off (override `openssh_server_settings` without the two timeout lines).
  - Changed defaults: the spec's table, shortened.
  - Example Playbook: valid YAML in current syntax.
  - Tests: install `tests/requirements.txt`, run the two scripts.

- [x] **Step 2: Check:** every changed default in `git diff origin/master -- defaults/main.yml`
  appears in the README, and the example playbook parses as YAML.

- [x] **Step 3: Commit** `Document supported systems and changed defaults`.

## Finish

Full run of `tests/lint.sh` and `tests/run.sh` for both images on the last commit, final review,
pre-merge review, then the PR. The last pre-merge commit sets the spec's status to `Implemented` and
marks this plan complete.
