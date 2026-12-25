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
  in_host ssh-keyscan -T 5 -p "$1" "${2:-127.0.0.1}" 2>/dev/null | grep ed25519 >/dev/null
}

silent() {
  for address in 127.0.0.1 ::1; do
    if answers "$1" "$address"; then fail "port $1 answers on $address$2"; fi
  done
}

answers_only_on() {
  answers "$1" || fail "port $1 does not answer"
  silent "$2" " after the move to $1"
}

stop_service() {
  [ "$socket" = active ] || return 0
  in_host systemctl start ssh.service
  in_host systemctl stop ssh.service
  if in_host test -e /run/sshd; then fail "/run/sshd still exists"; fi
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

starts() {
  in_host systemctl show --property=InvocationID --value ssh.service ssh.socket
}

snapshot() {
  in_host sh -c 'sha256sum "$1" && stat -c "%U:%G %a" "$1"' _ "$1"
}

rejected() {
  local file=$1 settings=$2 reason=${3:-failed to validate} before started
  before=$(snapshot "$file")
  started=$(starts)
  if apply -e "$settings"; then fail "accepted $settings"; fi
  grep -F "$reason" "$run" >/dev/null || fail "refused for another reason: $settings"
  [ "$(snapshot "$file")" = "$before" ] || fail "$file changed by $settings"
  [ "$(starts)" = "$started" ] || fail "OpenSSH restarted by $settings"
}

refused() {
  rejected "$@"
  answers 22 || fail "port 22 does not answer after $2"
}

if [ "$base" = debian:13 ]; then
  scenario "default lint rules"
  ANSIBLE_DEPRECATION_WARNINGS=true ansible-lint --offline --config-file /dev/null 2>&1 | tee "$run" || fail "the default lint rules find a problem"
  if grep -Ei 'deprecat(ion ?warning|ed\])' "$run" >/dev/null; then
    fail "deprecation warning from the default lint rules"
  fi
fi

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
stop_service
apply || fail "the second run fails"
recap changed=0

scenario "port change"
stop_service
apply -e '{"openssh_server_settings": ["Port 2222", "UsePAM yes", "UseLogin no"]}' || fail "port 2222 does not apply"
answers_only_on 2222 22
activation
apply -e '{"openssh_server_settings": ["Port 22", "UsePAM yes"]}' || fail "port 22 does not apply"
answers_only_on 22 2222
activation

scenario "check mode"
before=$(snapshot /etc/ssh/sshd_config)
apply --check --diff -e '{"openssh_server_settings": ["Port 2222", "UsePAM yes"]}' || fail "check mode fails"
grep -xF '+Port 2222' "$run" >/dev/null || fail "check mode does not show the new port"
recap changed=3
[ "$(snapshot /etc/ssh/sshd_config)" = "$before" ] || fail "check mode changed sshd_config"
answers_only_on 22 2222

scenario "several Host blocks"
apply -e '{"openssh_client_settings": {"example.com": ["Port 2200"], "\"quoted.example\"": ["Port 2250"], "*": ["Port 2300"]}}' || fail "Host blocks do not apply"
effective 'port 2200' ssh -G example.com
effective 'port 2250' ssh -G quoted.example
effective 'port 2300' ssh -G localhost

scenario "refused settings"
refused /etc/ssh/sshd_config '{"openssh_server_settings": ["Port 22", "Bogus yes"]}'
refused /etc/ssh/sshd_config '{"openssh_server_settings": ["Port 22", "HostKey /nonexistent"]}'
refused /etc/ssh/ssh_config '{"openssh_client_settings": {"*": ["Bogus yes"]}}'

scenario "settings that are only refused in place"
refused /etc/ssh/sshd_config '{"openssh_server_settings": ["Include /etc/ssh/sshd_config"]}' 'non-zero return code'
refused /etc/ssh/sshd_config '{"play_ignores_errors": true, "openssh_server_settings": ["Include /etc/ssh/sshd_config"]}' 'non-zero return code'
refused /etc/ssh/ssh_config '{"openssh_client_settings": {"*": ["Include ~/.ssh/other"]}}' 'non-zero return code'
in_host sh -c 'echo "Port 2200" >/etc/ssh/custom && chmod 0644 /etc/ssh/custom'
refused /etc/ssh/custom '{"openssh_config_path": "/etc/ssh/custom", "openssh_client_settings": {"*": ["Include /etc/ssh/custom"]}}' 'non-zero return code'
in_host sh -c 'chown nobody:nogroup /etc/ssh/custom && chmod 0600 /etc/ssh/custom'
refused /etc/ssh/custom '{"openssh_config_path": "/etc/ssh/custom", "openssh_server_settings": ["Include /etc/ssh/sshd_config"]}' 'non-zero return code'
in_host mv /etc/ssh/ssh_config /etc/ssh/ssh_config.away
if apply -e '{"openssh_client_settings": {"*": ["Include ~/.ssh/other"]}}'; then fail "accepted a new client config"; fi
grep -F 'non-zero return code' "$run" >/dev/null || fail "a new client config is refused for another reason"
if in_host test -e /etc/ssh/ssh_config; then fail "a refused new client config stays"; fi
in_host mv /etc/ssh/ssh_config.away /etc/ssh/ssh_config

scenario "host key gone, same settings"
settings='{"openssh_server_settings": ["Port 22", "HostKey /etc/ssh/ssh_host_ed25519_key"]}'
apply -e "$settings" || fail "one host key does not apply"
answers 22 || fail "port 22 does not answer with one host key"
in_host mv /etc/ssh/ssh_host_ed25519_key /etc/ssh/key.away
rejected /etc/ssh/sshd_config "$settings" 'non-zero return code'
in_host chmod 0600 /etc/ssh/sshd_config
ANSIBLE_FORCE_HANDLERS=true rejected /etc/ssh/sshd_config "$settings" 'non-zero return code'
in_host mv /etc/ssh/key.away /etc/ssh/ssh_host_ed25519_key
answers 22 || fail "port 22 does not answer with the host key back"

scenario "failed restart while the play ignores errors"
docker exec -d "$host" sh -c 'echo $$ >/run/port-taken && exec python3 -m http.server --bind :: 2223'
settings='"openssh_server_settings": ["Port 2223", "UsePAM yes"]'
if apply -e "{\"play_ignores_errors\": true, $settings}"; then
  fail "a failed restart is reported as success"
fi
grep -F 'Unable to restart service' "$run" >/dev/null || fail "the run fails for another reason"
in_host sh -c 'kill "$(cat /run/port-taken)"'
apply -e "{$settings}" || fail "the same settings fail once the port is free"
answers 2223 || fail "port 2223 does not answer after a failed restart"

scenario "server stopped on purpose"
in_host systemctl stop ssh.socket ssh.service
apply -e "{$settings}" || fail "the settings fail while the server is stopped"
silent 2223 " although the server was stopped on purpose"
apply -e '{"openssh_server_settings": ["Port 22", "UsePAM yes"]}' || fail "port 22 does not apply after a stop"
answers 22 || fail "port 22 does not answer after a stop"

scenario "client path that can lead to the server config"
before=$(snapshot /etc/ssh/sshd_config)
for path in /etc/ssh/./sshd_config '/etc/ssh/$NAME'; do
  if apply -e "{\"openssh_config_path\": \"$path\"}"; then fail "accepted $path"; fi
  grep -F openssh_config_path "$run" >/dev/null || fail "$path is refused for another reason"
  [ "$(snapshot /etc/ssh/sshd_config)" = "$before" ] || fail "sshd_config changed by $path"
done

scenario "symlinked config files"
for file in ssh_config sshd_config; do
  in_host sh -c "mv /etc/ssh/$file /etc/ssh/$file.real && ln -s $file.real /etc/ssh/$file"
done
before=$(snapshot /etc/ssh/ssh_config && snapshot /etc/ssh/sshd_config)
if apply -e '{"openssh_server_settings": ["Port 2222", "UsePAM yes"]}'; then
  fail "symlinked config files are accepted"
fi
for file in ssh_config sshd_config; do
  grep -iE "/etc/ssh/$file.*symlink|symlink.*/etc/ssh/$file" "$run" >/dev/null || fail "$file is not named as a symlink"
  in_host test -L "/etc/ssh/$file" || fail "$file is no longer a symlink"
done
after=$(snapshot /etc/ssh/ssh_config && snapshot /etc/ssh/sshd_config)
[ "$after" = "$before" ] || fail "a symlinked config file changed"

echo "PASSED: $base"
