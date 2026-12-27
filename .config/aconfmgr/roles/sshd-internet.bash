# The way in from the internet: a second sshd, on a port of its own, which the
# home gateway opens to this host (Aetf/kluster, docs/physical/homelab-host.md;
# Aetf/kluster-ops#1348). It exists apart from the main sshd because that one
# admits accounts and keys that have no business on the internet: virt, whose
# key CI holds, jiahui, whose keys a webhook adds, and whatever userdbctl or
# ~/.ssh/authorized_keys names. Nothing here includes the main one's drop-ins,
# so a login added there never becomes reachable from outside.
#
# `systemctl stop sshd-internet` closes the entry and leaves open sessions and
# every other login alone.

# The role ssh installs openssh.

cat > "$(CreateFile /etc/ssh/sshd_internet_config)" <<'EOC'
Port 59902
PidFile none
AllowUsers aetf
AuthorizedKeysFile /etc/ssh/internet_keys/%u
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
UsePAM yes
PrintMotd no
ClientAliveInterval 30
ClientAliveCountMax 3
Subsystem sftp /usr/lib/ssh/sftp-server
EOC

# Who gets in, a line for each key: the operator's, which the phone and the XPS
# hold. A key here opens everything aetf has.
# The list is root's, unlike ~/.ssh/authorized_keys, so nothing that runs as
# aetf can add to it.
cat > "$(CreateFile /etc/ssh/internet_keys/aetf)" <<'EOC'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIrkyj/3KO1yGb64DtnWATevH+lH9EtXyC3Rgt9b7QXP aetf@unlimited-code.works
EOC

# The distribution's sshd.service, on the configuration above.
cat > "$(CreateFile /etc/systemd/system/sshd-internet.service)" <<'EOC'
[Unit]
Description=OpenSSH daemon for logins from the internet
Documentation=man:sshd(8) man:sshd_config(5)
Wants=sshdgenkeys.service
After=network.target sshdgenkeys.service

[Service]
Type=notify-reload
ExecStart=/usr/bin/sshd -D -f /etc/ssh/sshd_internet_config
KillMode=process
Restart=always

[Install]
WantedBy=multi-user.target
EOC
SystemdEnable --from-file /etc/systemd/system/sshd-internet.service
