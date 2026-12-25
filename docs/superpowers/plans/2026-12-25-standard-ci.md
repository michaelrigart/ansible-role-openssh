# Standard CI for openssh

**Status:** Implemented by the pull request from `feat/standard-ci`; Task 4 runs on that pull request
**Goal:** the openssh role runs the standard CI and is ready to publish from a version tag.

**Spec:** [One standard CI and Galaxy release for the 26 roles](https://github.com/michaelrigart/ansible-role-aliases/blob/609a894b6ab9e0be755699931f11b58093425dab/docs/superpowers/specs/2026-12-25-standard-ci-design.md)
in `michaelrigart/ansible-role-aliases`, step 3. Its mandate binds this plan. The worked example is
[the aliases plan](https://github.com/michaelrigart/ansible-role-aliases/blob/feat/standard-ci/docs/superpowers/plans/2026-12-25-standard-ci-1-aliases.md).

The line's own session does the tasks in order; they are small and build on each other.

## What is special here

- `tests/run.sh` already meets the contract: it takes the image, runs on the host and exits non-zero when
  a check fails. It gets one step more, the old lint command (Task 3). It refuses any image but `ubuntu:24.04` and `debian:13`,
  because it must know whether SSH is socket-activated there.
- There is no `tests/cases.sh`: every check runs from the host against a container with systemd, because
  the test restarts OpenSSH and connects to it. Nothing runs as a script inside the container.
- The tests connect through `community.docker.docker`, so `tests/requirements.txt` also gets
  `ansible==14.7.0`.
- `tests/test.yml` is the only YAML file directly in `tests/`, and it is a playbook. Nothing moves.

## Constraints

- `.github/workflows/ci.yml`, `tests/lint.sh` and `.ansible-lint` are byte for byte the files of
  aliases, with the same file modes.
- Pins, exactly: `ansible==14.7.0`, `ansible-core==2.21.7`, `ansible-lint==26.11.1`,
  `cryptography==50.0.2`. No other dependency.
- `tasks`, `handlers`, `templates` and `defaults` do not change. If the role itself is at fault under
  the newer Ansible, it is parked for Michael with the cause.
- The role tests run on GitHub, on the pull request, and not on this machine. Local checks are those
  without a container.
- Nothing in this plan pushes a tag.

## Task 1: The shared files

**Depends on:** nothing

**Files:** `.github/workflows/ci.yml`, `tests/lint.sh`, `.ansible-lint` (new), `tests/requirements.txt`

- [x] Copy the three files from `origin/feat/standard-ci` of aliases, or from its `main` once merged, and
  set the four pins.
- [x] `git hash-object` gives the same id as in aliases for each of the three, and `tests/lint.sh` is
  executable.
- [x] `tests/lint.sh` exits 0 with `Profile 'production' was required, and it passed`. It fails with a
  broken second playbook in `tests/`. Remove that playbook.
- [x] Commit: `Run the standard CI and publish from a version tag`

## Task 2: Metadata and README

**Depends on:** nothing

**Files:** `meta/main.yml`, `README.md`

- [x] Add `namespace: michaelrigart` as the first key of `galaxy_info`. In the README, use
  `michaelrigart.openssh` in the example and name ansible 14.7, the version the tests now use.
- [x] Galaxy's importer 0.4.45, in scratch, with `ansible-lint` on the `PATH`, loads the role without an
  error or a lint finding and reads the namespace `michaelrigart` from its metadata. Without
  `role_name`, Galaxy takes the name `openssh` from the repository's name.
- [x] `MichaelRigart.` appears nowhere in `README.md`, `meta` or `tests`.
- [x] `tests/lint.sh` passes.
- [x] Commit: `Publish under the michaelrigart namespace`

## Task 3: The lint rules that the shared profile leaves out

**Depends on:** Task 1

**Files:** `tests/run.sh`

The profile `production` switches off five default rules that the old CI ran. Decision 2 of the
[spec](https://github.com/michaelrigart/ansible-role-aliases/blob/feat/standard-ci-2/docs/superpowers/specs/2026-12-25-standard-ci-design.md)
keeps them in `tests/run.sh`.

- [x] For `debian:13`, before it builds the image, `tests/run.sh` runs `ansible-lint --offline --config-file
  /dev/null`, with `ANSIBLE_DEPRECATION_WARNINGS=true`. A failure, or a match for the pattern of
  `tests/lint.sh` in its output, fails the script. The old command had no `--strict`, so this one has none.
- [x] With a stand-in for `docker`: `strategy: free` in `tests/test.yml` breaks the rule `run-once`. It
  passes `tests/lint.sh` and fails here. A linter that prints a deprecation warning fails here too. The
  role as it is passes. A wrong module option does not fail: without `--strict` the rule `args` only
  warns, in the old CI as well.
- [x] Commit: `Keep the lint rules that the shared profile leaves out`

## Task 4: On GitHub

**Depends on:** Tasks 1 to 3

- [ ] Compare the shared files with aliases once more, and copy them again if they changed. Then the
  final review and Codex's pre-merge review.
- [ ] Push `feat/standard-ci` and open the PR with the table below and a link to the spec. `lint`, both
  `role` jobs and `ci` are green; `publish` is skipped. This is the test of both systems under the new
  versions.
- [x] Push one commit with one expected value in `tests/run.sh` changed. Both `role` jobs and `ci` must turn
  red. Then put the branch back on the reviewed head with `--force-with-lease`, and wait for green.
- [x] The PR is on hold until the `publish` job of `v1.0.0` in aliases is green and the shared files still
  equal those on the `main` of aliases.

## Old and new

| Today | Where it runs now |
|---|---|
| Syntax check of `tests/test.yml` | `tests/lint.sh`, every playbook in `tests/` |
| `ansible-lint`, offline, default rules | the same command, in `tests/run.sh` on `debian:13` |
| | new: `tests/lint.sh` with profile `production` and `strict`, where a warning fails too |
| No deprecation warning in either | the same, in both scripts |
| `tests/run.sh` on `ubuntu:24.04` and `debian:13`, every scenario | the same scenarios, in the `role` job |
| No deprecation warning while the role runs | the same, in `tests/run.sh` |
| On pull requests and pushes to `main` | the same, and on version tags |
