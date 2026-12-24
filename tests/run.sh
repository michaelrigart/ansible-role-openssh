#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

base=${1:-}
case $base in
  ubuntu:24.04) socket=active ;;
  debian:13) socket=inactive ;;
  *)
    echo "usage: tests/run.sh ubuntu:24.04|debian:13" >&2
    exit 2
    ;;
esac

image=openssh-role-test:${base/:/-}
host=openssh-role-test-$$
export ANSIBLE_PIPELINING=true
run=$(mktemp "${TMPDIR:-/tmp}/openssh-role.XXXXXX")
trap 'docker rm -f "$host" >/dev/null 2>&1 || true; rm -f "$run"' EXIT

scenario() {
  echo "=== $base: $*"
}

fail() {
  echo "FAILED on $base: $*" >&2
  exit 1
}

in_host() {
  docker exec "$host" "$@"
}

apply() {
  local status=0
  ansible-playbook -i "$host," -c community.docker.docker tests/test.yml "$@" 2>&1 | tee "$run" || status=$?
  if grep -F '[DEPRECATION WARNING]' "$run" >/dev/null; then
    fail "deprecation warning"
  fi
  return "$status"
}

recap() {
  grep -E "^$host .* $1 " "$run" >/dev/null || fail "recap does not show $1"
}

answers() {
  in_host ssh-keyscan -T 5 -p "$1" 127.0.0.1 2>/dev/null | grep ed25519 >/dev/null
}

answers_only_on() {
  answers "$1" || fail "port $1 does not answer"
  if answers "$2"; then fail "port $2 still answers"; fi
}

activation() {
  [ "$(in_host systemctl is-active ssh.socket || true)" = "$socket" ] || fail "ssh.socket is not $socket"
  [ "$(in_host systemctl is-active ssh.service || true)" = active ] || fail "ssh.service is not active"
}

without_warnings() {
  local messages
  messages=$(in_host "$@" 2>&1 >/dev/null) || fail "$*: $messages"
  if grep -iE 'deprecated|unsupported|bad' <<<"$messages"; then
    fail "$* prints a warning"
  fi
}

effective() {
  local expected=$1
  shift
  in_host "$@" 2>/dev/null | grep -xF "$expected" >/dev/null || fail "$* does not show $expected"
}

checksum() {
  in_host sha256sum "$1"
}

refused() {
  local file=$1 settings=$2 before
  before=$(checksum "$file")
  if apply -e "$settings"; then fail "accepted $settings"; fi
  grep -F 'failed to validate' "$run" >/dev/null || fail "refused for another reason: $settings"
  [ "$(checksum "$file")" = "$before" ] || fail "$file changed by $settings"
  answers 22 || fail "port 22 does not answer after $settings"
}

docker build -q --build-arg "BASE=$base" -t "$image" tests/container
docker run -d --name "$host" --privileged --cgroupns=private --tmpfs /run --tmpfs /run/lock "$image"
state=
for _ in $(seq 60); do
  state=$(in_host systemctl is-system-running 2>/dev/null || true)
  case $state in running | degraded) break ;; esac
  sleep 1
done
case $state in running | degraded) ;; *) fail "systemd did not start: $state" ;; esac

scenario "defaults"
apply || fail "the defaults do not apply"
without_warnings sshd -G
without_warnings ssh -G localhost
effective 'channeltimeout session:*=1750' sshd -G
effective 'unusedconnectiontimeout 1750' sshd -G
answers 22 || fail "port 22 does not answer"
activation

scenario "second run changes nothing"
apply || fail "the second run fails"
recap changed=0

scenario "port change"
if [ "$socket" = active ]; then
  in_host systemctl stop ssh.service
  if in_host test -e /run/sshd; then fail "/run/sshd still exists"; fi
fi
apply -e '{"openssh_server_settings": ["Port 2222", "UsePAM yes", "UseLogin no"]}' || fail "port 2222 does not apply"
answers_only_on 2222 22
activation
apply -e '{"openssh_server_settings": ["Port 22", "UsePAM yes"]}' || fail "port 22 does not apply"
answers_only_on 22 2222
activation

scenario "check mode"
before=$(checksum /etc/ssh/sshd_config)
apply --check --diff -e '{"openssh_server_settings": ["Port 2222", "UsePAM yes"]}' || fail "check mode fails"
grep -xF '+Port 2222' "$run" >/dev/null || fail "check mode does not show the new port"
recap changed=2
[ "$(checksum /etc/ssh/sshd_config)" = "$before" ] || fail "check mode changed sshd_config"
answers_only_on 22 2222

scenario "several Host blocks"
apply -e '{"openssh_client_settings": {"example.com": ["Port 2200"], "*": ["Port 2300"]}}' || fail "Host blocks do not apply"
effective 'port 2200' ssh -G example.com
effective 'port 2300' ssh -G localhost

scenario "refused settings"
refused /etc/ssh/sshd_config '{"openssh_server_settings": ["Port 22", "Bogus yes"]}'
refused /etc/ssh/sshd_config '{"openssh_server_settings": ["Port 22", "HostKey /nonexistent"]}'
refused /etc/ssh/ssh_config '{"openssh_client_settings": {"*": ["Bogus yes"]}}'

scenario "client path that can lead to the server config"
before=$(checksum /etc/ssh/sshd_config)
for path in /etc/ssh/./sshd_config '/etc/ssh/$NAME'; do
  if apply -e "{\"openssh_config_path\": \"$path\"}"; then fail "accepted $path"; fi
  grep -F openssh_config_path "$run" >/dev/null || fail "$path is refused for another reason"
  [ "$(checksum /etc/ssh/sshd_config)" = "$before" ] || fail "sshd_config changed by $path"
done

scenario "symlinked config files"
for file in ssh_config sshd_config; do
  in_host sh -c "mv /etc/ssh/$file /etc/ssh/$file.real && ln -s $file.real /etc/ssh/$file"
done
before=$(checksum /etc/ssh/ssh_config && checksum /etc/ssh/sshd_config)
if apply -e '{"openssh_server_settings": ["Port 2222", "UsePAM yes"]}'; then
  fail "symlinked config files are accepted"
fi
for file in ssh_config sshd_config; do
  grep -iE "/etc/ssh/$file.*symlink|symlink.*/etc/ssh/$file" "$run" >/dev/null || fail "$file is not named as a symlink"
  in_host test -L "/etc/ssh/$file" || fail "$file is no longer a symlink"
done
after=$(checksum /etc/ssh/ssh_config && checksum /etc/ssh/sshd_config)
[ "$after" = "$before" ] || fail "a symlinked config file changed"

echo "PASSED: $base"
