# Host preparation for the kluster physical stack
# (kluster docs/physical/homelab-host.md §4): the dedicated service user
# the pulumi-libvirt provider connects as over qemu+ssh, the cluster
# VLAN bridge with the host's leg on it, and the nodatacow subvolume
# holding the worker's disk image. The libvirt storage pool over that
# subvolume is not declared here — libvirt rewrites its own
# /etc/libvirt/storage XML, so the pool is defined at import time.
#
# libvirt-group membership is root-equivalent in effect (domain XML can
# map any host device), so the virt account carries nothing else: no
# other groups, no password, one key.
#
# Only /etc files are managed here: sysusers creates users but never
# their homes, and the companion mechanism for those is tmpfiles.d —
# ordered after sysusers at boot, so the virt owner always resolves.
# (aconfmgr installing a virt-owned path directly fails on a host where
# the user does not exist yet.) First activation without a reboot:
#   sudo systemd-sysusers && sudo systemd-tmpfiles --create
#   sudo networkctl reload

cat > "$(CreateFile /etc/sysusers.d/kluster-virt.conf)" <<SYSUSERS
u virt - "kluster libvirt service user" /home/virt /bin/sh
m virt libvirt
SYSUSERS

# `f` writes its argument only when it creates the file, so a live
# authorized_keys is never clobbered; sshd does not mind the missing
# trailing newline.
cat > "$(CreateFile /etc/tmpfiles.d/kluster-virt.conf)" <<TMPFILES
d /home/virt 0700 virt virt -
d /home/virt/.ssh 0700 virt virt -
f /home/virt/.ssh/authorized_keys 0600 virt virt - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIE+R1pe61Q5SY2yPX2TSih7b7ZgQsWlXggjWNPN1652H kluster-physical@libvirt
TMPFILES

# The worker VM's network (homelab-host.md §2): VLAN 7 tagged on the
# physical NIC, bridged as kvmbr1, with a host leg at 192.168.70.2 so
# host<->worker NFS traffic stays on the box instead of hairpinning
# through the UDM. Same mechanism as the HAOS iot/kvmbr0 pair; the wired
# NIC keeps its untagged address and the default route. 15-wired.network
# carries the matching VLAN= association.
CopyFile /etc/systemd/network/13-kluster.netdev
CopyFile /etc/systemd/network/12-kvmbr1.netdev
CopyFile /etc/systemd/network/21-kluster-kvmbr1.network
CopyFile /etc/systemd/network/26-kvmbr1.network

# The worker's disk image storage (homelab-host.md §1): a dedicated
# nodatacow subvolume, which also keeps the image out of any host
# snapshot/send scope. tmpfiles expresses both halves: `v` creates a
# btrfs subvolume where `d` would create a plain directory, and `h`
# sets +C on it — which governs files created inside from then on but
# never rewrites pre-existing ones (those need cp --reflink=never to a
# new file to actually shed CoW).
cat > "$(CreateFile /etc/tmpfiles.d/kluster-libvirt-storage.conf)" <<TMPFILES
v /var/lib/libvirt/kluster 0755 root root -
h /var/lib/libvirt/kluster - - - - +C
TMPFILES

# The homelab host's ZeroTier member listens on one UDP port, 9994, and on
# no other, so that the gateway's port forward of WAN UDP 9994 reaches it and
# peers outside home get a direct path (kluster-ops#881). It is not the
# gateway's own 9993: on that port the gateway would rewrite this host's
# source port, and peers would learn a port nothing forwards. The number is
# `kluster.conventions.overlay.HOMELAB_PORT`, which the forward is declared
# from. A non-zero `secondaryPort` beside `allowSecondaryPort: false` is
# never bound, and it stops the daemon's offline rebind from binding a random
# secondary port after an outage (ZeroTier 1.16.2, OneService.cpp's
# bind-refresh branch checks only `_secondaryPort == 0`); the daemon logs a
# warning about manual ports for it. `f+` rewrites the file at every boot, before zerotier-one starts;
# nothing on the host writes it through the daemon's API. First activation:
#   sudo systemd-tmpfiles --create /etc/tmpfiles.d/kluster-zerotier.conf
#   sudo systemctl restart zerotier-one
cat > "$(CreateFile /etc/tmpfiles.d/kluster-zerotier.conf)" <<'TMPFILES'
f+ /var/lib/zerotier-one/local.conf 0644 root root - {"settings":{"primaryPort":9994,"secondaryPort":9995,"allowSecondaryPort":false,"portMappingEnabled":false}}
TMPFILES

# The cluster's VMs on this host are declared by the kluster physical
# stack (`libvirt.Domain`, named `kluster-<node>`, autostart on), and
# libvirt writes their definitions and autostart links itself. They are
# the stack's state, not this configuration's, so aconfmgr leaves them be.
IgnorePath '/etc/libvirt/qemu/kluster-*.xml'
IgnorePath '/etc/libvirt/qemu/autostart/kluster-*.xml'
