Ansible OpenSSH Role
=====================

An ansible role for installing and configuring OpenSSH

Requirements
------------

- Ubuntu 24.04 or Debian 13, with systemd
- ansible-core 2.21 (ansible 14.2)

Role Variables
--------------

| Variable | Type | Content |
|---|---|---|
| `openssh_config_path` | path | Where the client config is written. Default: `/etc/ssh/ssh_config`. The role refuses a file named `sshd_config` and a path with a `$` |
| `openssh_client_settings` | dict | Per `Host` pattern, a list of client settings |
| `openssh_server_settings` | list | The server settings |

```yaml
openssh_client_settings:
  'example.com':
    - 'Port 2222'
  '*':
    - 'ForwardAgent no'

openssh_server_settings:
  - 'Port 22'
  - 'PermitRootLogin prohibit-password'
  - 'PasswordAuthentication no'
  - 'KbdInteractiveAuthentication no'
  - 'UsePAM yes'
  - 'Subsystem sftp /usr/lib/openssh/sftp-server'
```

Your value replaces the default as a whole, so list every setting you need. See `defaults/main.yml`
for the defaults. OpenSSH uses the first match, so put `*` last.

The role writes both config files in full. Files in `/etc/ssh/sshd_config.d` and
`/etc/ssh/ssh_config.d` are not read, unless you add an `Include` setting.

OpenSSH checks each file before the role replaces the old one, and again in place on every run. If
it rejects a file, the role puts the old files back, does not restart OpenSSH, and the run fails.

A refused file, a failed restart and a lost connection stop the run even when your play sets
`ignore_errors` or `ignore_unreachable`. After a failed restart, fix the cause and run the role
again: it starts the failed server. A server that you stopped yourself stays stopped until a run
changes the server config: that run starts it.

The client check runs for `localhost`, so it does not see a value that only fails for another host,
such as a wrong `%` token in `HostName`. Files that the client config includes must be readable by
every user.

If one of the two files is a symlink, the role stops before it changes either of them. Replace the
link with a regular file first.

Changing the port or who can log in
-----------------------------------

Some valid settings can still lock you out. Keep an SSH session open while you apply them; open
sessions survive the restart. Check that:

- your public key is already on the host: the defaults refuse password logins
- no other process uses the new `Port`
- the firewall allows the new `Port`
- your inventory uses the new `Port` (`ansible_port`) after the change
- settings such as `AllowUsers` include your own user

Idle sessions
-------------

By default the server closes a session after 1750 seconds (29 minutes) without traffic. That
includes a command that prints nothing for that long: it is cut off and `ssh` exits with 255. To turn
this off, set `openssh_server_settings` without `ChannelTimeout` and `UnusedConnectionTimeout`.

Changed defaults
----------------

Current OpenSSH no longer knows some of the old defaults. These changed:

| Where | Change |
|---|---|
| Server | Removed, because OpenSSH ignores them: `Protocol`, `UsePrivilegeSeparation`, `KeyRegenerationInterval`, `ServerKeyBits`, `RSAAuthentication`, `RhostsRSAAuthentication`, `KerberosGetAFSToken`, `UseLogin` |
| Server | `ClientAliveInterval 1750` and `ClientAliveCountMax 0` are now `ChannelTimeout session:*=1750` and `UnusedConnectionTimeout 1750`. The old pair stopped closing idle sessions in OpenSSH 8.2 |
| Client | Removed, because OpenSSH ignores them: `Protocol`, `RhostsRSAAuthentication`, `RSAAuthentication`, `Cipher`, `CompressionLevel`, `UsePrivilegedPort` |
| Client | Removed `MACs`: the list was outdated and OpenSSH rejects it. OpenSSH's own list applies |
| Client | Removed the second `ConnectTimeout` and `StrictHostKeyChecking`, which never took effect |
| Client | `PermitLocalCommand: no` is now `PermitLocalCommand no` |
| Both | `ChallengeResponseAuthentication` is now `KbdInteractiveAuthentication` |

`Host` patterns are now written exactly as you give them. The role used to escape `&`, `<`, `>` and
quotes as HTML.

Example Playbook
-------------------------

```yaml
- hosts: servers
  roles:
    - role: MichaelRigart.openssh
      become: true
```

Tests
-----

`tests/run.sh` needs Docker. It applies the role in a container with systemd and checks the result.

```sh
pip install -r tests/requirements.txt
tests/lint.sh
tests/run.sh ubuntu:24.04
tests/run.sh debian:13
```

License
-------

GPLv3

Author Information
------------------

Michaël Rigart <michael@netronix.be>
