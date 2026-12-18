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

# The worker's pool disk (homelab-host.md §1): a sparse raw file in a
# dataset of its own on the fast pool, under a refreservation of the
# disk's length and 1 %, so the guest's writes never meet a full pool
# (QEMU pauses a guest whose host is full). The libvirt pool `kluster-fast`
# is the dataset's volumes/ directory, which exists only while the dataset
# is mounted: with fast unmounted the pool and the worker do not start,
# rather than a new disk landing on the root filesystem. Every other
# property is the pool's (16K records, lz4, sync=standard); nothing
# snapshots it. The directory is kluster's HOMELAB_POOL_DISK_DIR.
# MANUAL: zfs create -o mountpoint=/var/lib/libvirt/kluster-fast -o refreservation=213G fast/kluster && install -d -m 0755 /var/lib/libvirt/kluster-fast/volumes

# The ZeroTier daemon's ports and its port mapping. It binds its primary
# port, 9993, and a third port, 9994, which it asks the gateway's NAT-PMP
# or UPnP service on the server LAN to map at the same number outside, so
# peers outside home get a direct path. 9994 is
# `kluster.conventions.overlay.HOMELAB_PORT`, and kluster's
# docs/physical/gateway.md §4.2 rule 8 is the gateway's half; a change to
# the port lands here first and in that constant second.
# - `portMappingEnabled` binds the third port and asks the gateway to map
#   it, never the primary; `tertiaryPort` fixes it, since unset it is
#   random at each start.
# - `primaryPort` is the default, stated so the file names every port bound.
# - `secondaryPort` equal to the primary, with `allowSecondaryPort` off:
#   no secondary port is bound, and the set value keeps the daemon from
#   binding a random one when it rebinds after an outage.
# `f+` rewrites the file at every boot, before zerotier-one starts, and the
# daemon reads it only at start. First activation, and after any change:
#   sudo systemd-tmpfiles --create /etc/tmpfiles.d/kluster-zerotier.conf
#   sudo systemctl restart zerotier-one
cat > "$(CreateFile /etc/tmpfiles.d/kluster-zerotier.conf)" <<'TMPFILES'
f+ /var/lib/zerotier-one/local.conf 0644 root root - {"settings":{"primaryPort":9993,"secondaryPort":9993,"allowSecondaryPort":false,"portMappingEnabled":true,"tertiaryPort":9994}}
TMPFILES

# The cluster's VMs on this host are declared by the kluster physical
# stack (`libvirt.Domain`, named `kluster-<node>`, autostart on), and
# libvirt writes their definitions and autostart links itself. They are
# the stack's state, not this configuration's, so aconfmgr leaves them be.
IgnorePath '/etc/libvirt/qemu/kluster-*.xml'
IgnorePath '/etc/libvirt/qemu/autostart/kluster-*.xml'
