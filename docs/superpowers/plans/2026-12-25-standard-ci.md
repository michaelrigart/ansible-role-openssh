# Standard CI for openssh

**Status:** In progress
**Goal:** the openssh role runs the standard CI and is ready to publish from a version tag.

**Spec:** [One standard CI and Galaxy release for the 26 roles](https://github.com/michaelrigart/ansible-role-aliases/blob/609a894b6ab9e0be755699931f11b58093425dab/docs/superpowers/specs/2026-12-25-standard-ci-design.md)
in `michaelrigart/ansible-role-aliases`, step 3. Its mandate binds this plan. The worked example is
[the aliases plan](https://github.com/michaelrigart/ansible-role-aliases/blob/feat/standard-ci/docs/superpowers/plans/2026-12-25-standard-ci-1-aliases.md).

The line's own session does the tasks in order; they are small and build on each other.

## What is special here

- `tests/run.sh` already meets the contract and does not change. It takes the image, runs on the host
  and exits non-zero when a check fails. It refuses any image but `ubuntu:24.04` and `debian:13`,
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
- One test container at a time. Nothing in this plan pushes a tag.

## Task 1: The shared files

**Depends on:** nothing

**Files:** `.github/workflows/ci.yml`, `tests/lint.sh`, `.ansible-lint` (new), `tests/requirements.txt`

- [ ] Copy the three files from `origin/feat/standard-ci` of aliases, or from its `main` once merged, and
  set the four pins.
- [ ] `git hash-object` gives the same id as in aliases for each of the three, and `tests/lint.sh` is
  executable.
- [ ] `tests/lint.sh` exits 0 with `Profile 'production' was required, and it passed`. It fails with a
  broken second playbook in `tests/`. Remove that playbook.
- [ ] `tests/run.sh ubuntu:24.04` and `tests/run.sh debian:13` end with `PASSED` under the new versions.
- [ ] With one expected value in `tests/run.sh` changed, it exits non-zero with `FAILED on`. Restore it.
- [ ] Commit: `Run the standard CI and publish from a version tag`

## Task 2: Metadata and README

**Depends on:** nothing

**Files:** `meta/main.yml`, `README.md`

- [ ] Add `namespace: michaelrigart` as the first key of `galaxy_info`. In the README, use
  `michaelrigart.openssh` in the example and name ansible 14.7, the version the tests now use.
- [ ] Galaxy's importer 0.4.45, in scratch, with `ansible-lint` on the `PATH`, loads the role without an
  error or a lint finding and reads the namespace `michaelrigart` from its metadata. Without
  `role_name`, Galaxy takes the name `openssh` from the repository's name.
- [ ] `MichaelRigart.` appears nowhere in `README.md`, `meta` or `tests`.
- [ ] `tests/lint.sh` passes.
- [ ] Commit: `Publish under the michaelrigart namespace`

## Task 3: On GitHub

**Depends on:** Tasks 1 and 2

- [ ] Compare the shared files with aliases once more, and copy them again if they changed. Then the
  final review and Codex's pre-merge review.
- [ ] Push `feat/standard-ci` and open the PR with the table below and a link to the spec. `lint`, both
  `role` jobs and `ci` are green; `publish` is skipped.
- [ ] The PR is on hold until the `publish` job of `v1.0.0` in aliases is green and the shared files still
  equal those on the `main` of aliases.

## Old and new

| Today | Where it runs now |
|---|---|
| Syntax check of `tests/test.yml` | `tests/lint.sh`, every playbook in `tests/` |
| `ansible-lint`, offline, default profile | the same, with profile `production` and `strict`: a warning fails too |
| No deprecation warning in either | the same |
| `tests/run.sh` on `ubuntu:24.04` and `debian:13`, every scenario | the same script, unchanged, in the `role` job |
| No deprecation warning while the role runs | the same, in `tests/run.sh` |
| On pull requests and pushes to `main` | the same, and on version tags |
