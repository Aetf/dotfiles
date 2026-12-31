# Our zfs based NAS setup

# Disk enclosure setup
CopyFile /etc/udev/rules.d/92-scsi-sg.rules
AddPackage lsscsi
AddPackage sg3_utils
AddPackage $FOREIGN ledmonutils

# zfs related setup
AddPackage linux-lts-headers
AddPackage $FOREIGN zfs-utils
AddPackage zfs-dkms

# Disable dracut zfs boot module as we don't boot with that,
# also the module makes the system unbootable due to a missing service file
# See openzfs/zfs#13573 and openzfs/zfs#13574
echo 'omit_dracutmodules+=" zfs "' > "$(CreateFile /etc/dracut.conf.d/no-zfs.conf)"

# The ARC's ceiling: 32 GiB of the host's 128 (kluster-ops#948). OpenZFS's
# default is all of RAM but 1 GiB; the ARC yields under pressure, but slowly
# against a burst, so a stated ceiling leaves the VMs, the legacy cluster and
# the dispatch gates a known floor. The module loads from the root filesystem
# (not the initramfs, above), so this file applies at its load; a running
# module takes the same value through /sys/module/zfs/parameters/zfs_arc_max.
echo 'options zfs zfs_arc_max=34359738368' > "$(CreateFile /etc/modprobe.d/zfs.conf)"

# Automatic import of zfs pools
SystemdEnable zfs-utils /usr/lib/systemd/system/zfs-import-cache.service
SystemdEnable zfs-utils /usr/lib/systemd/system/zfs-import.target
## On a cold start the enclosure spins its disks up one after another, and
## systemd-udev-settle only covers the devices the kernel has already found, so
## an import ordered after it alone can run with members still missing and leave
## the pool degraded. Wait for the members themselves; ZFS keeps their paths in
## the pool cache file, so replacing a disk needs no change here.
cat >"$(CreateFile /usr/local/bin/zfs-wait-vdevs 755)" <<'EOF'
#!/bin/sh
# Usage: zfs-wait-vdevs [CACHEFILE [TIMEOUT]]
# Wait until udev has initialized every vdev path recorded in a ZFS pool cache
# file. Exits non-zero if any is still missing after TIMEOUT seconds.
set -eu
cache=${1:-/etc/zfs/zpool.cache}
timeout=${2:-90}
paths=$(zdb -C -U "$cache" | sed -n "s/^ *path: '\(.*\)'\$/\1/p")
[ -n "$paths" ] || { echo "no vdev paths in $cache" >&2; exit 1; }
echo "waiting up to ${timeout}s for the vdevs in $cache:"
echo "$paths"
# shellcheck disable=SC2086 # one argument per path
exec udevadm wait --timeout="$timeout" $paths
EOF
## The "-" lets a boot with a dead disk go on to a degraded import.
cat >"$(CreateFile /etc/systemd/system/zfs-import-cache.service.d/wait-vdevs.conf)" <<'EOF'
[Service]
ExecStartPre=-/usr/local/bin/zfs-wait-vdevs
EOF

# Automatic mount using zfs-mount-generator(8)
SystemdEnable zfs-utils /usr/lib/systemd/system/zfs-zed.service
SystemdEnable zfs-utils /usr/lib/systemd/system/zfs.target
## Make zed use standard direcotry path
cat >$(CreateFile /etc/systemd/system/zfs-zed.service.d/std-path.conf) <<'EOF'
[Service]
RuntimeDirectory=zed
StateDirectory=zed
ExecStart=
ExecStart=/usr/bin/zed -F -s ${STATE_DIRECTORY}/zed.state -p ${RUNTIME_DIRECTORY}/zed.pid
EOF

# Periodic scrub
SystemdEnable --name zfs-scrub-monthly@nas.timer zfs-utils /usr/lib/systemd/system/zfs-scrub-monthly@.timer

# MANUAL: create pool and touch /etc/zfs/zfs-list.cache/<pool-name>
# ashift=12 sets the sector size to be 4k rather than 512B default.
# The pool is two 4-disk raidz2 vdevs (4x 16T, and 4x 14T of mixed models).
# autoexpand=on lets a vdev grow once all its disks are replaced with larger
# ones, so capacity is upgraded in place by `zpool replace`, one vdev at a time.
# MANUAL: sudo zpool create -o ashift=12 -o autoexpand=on -m /mnt/nas nas raidz2 /dev/disk/by-id/ata-ST16000NT001-3LV101_ZRS1ZC21 /dev/disk/by-id/ata-ST16000NT001-3LV101_ZRS1YF7Q /dev/disk/by-id/ata-ST16000NT001-3LV101_ZRS1WCQE /dev/disk/by-id/ata-ST16000NT001-3LV101_ZRS1WALC raidz2 /dev/disk/by-id/ata-ST14000NE0008-2JK101_ZHZ68JKA /dev/disk/by-id/ata-ST14000NE0008-2JK101_ZHZ68JNJ /dev/disk/by-id/ata-ST14000NE0008-2RX103_QV1ZEBLA /dev/disk/by-id/ata-WDC_WD140EDGZ-11B1PA0_Y6G2MYYC
# MANUAL: auto mount cache: mkdir /etc/zfs/zfs-list.cache && touch /etc/zfs/zfs-list.cache/nas && zfs set canmount=on nas
#
# Datasets besides the pool root, with the properties that are not defaults.
# nas/scratch backs the k8s local-path-scratch StorageClass (kluster-code
# src/local-path): per-pod volumes a job may fill at full speed (CI runner
# image stores, cargo targets), kept off the root nvme that etcd lives on.
# local-path enforces no size, so the refquota is the only bound; it is
# mounted outside /mnt/nas because it is not NAS content and must not be
# exported or shared. k3s orders itself after this mount (see the host file).
# sync=disabled because everything on it is disposable: CI tools fsync
# heavily (uv installing interpreters, cargo's SQLite global cache), and each
# fsync is a ZIL commit that waits on a cache flush from every disk in the
# raidz2, so it goes at the pace of the slowest disk. With the WD140EDGZ in
# the pool, that stalled CI jobs for minutes with no output. Losing the last
# few seconds of writes on a crash is fine for data that is thrown away anyway.
# MANUAL: zfs create -o mountpoint=/var/lib/scratch -o refquota=50G -o compression=lz4 -o atime=off -o sync=disabled nas/scratch
#
# nas/build holds host-side build output from interactive and agent sessions
# (cargo targets, per-task jj workspaces): the root nvme is DRAM-less and its
# write latency stalls etcd's fdatasync, so heavy compile writes stay off it.
# Same reasoning as nas/scratch for sync=disabled and for living outside
# /mnt/nas (disposable, not NAS content, not exported); owned by aetf because
# user sessions write it, not pods. The refquota is the only bound.
# MANUAL: zfs create -o mountpoint=/var/lib/build -o refquota=200G -o compression=lz4 -o atime=off -o sync=disabled nas/build && chown aetf:aetf /var/lib/build

#
# nas/immich holds immich's photo library, in a dataset of its own so that its
# snapshots pin nothing of the rest of the NAS. It is made and filled by the
# runbook in kluster's docs/operations.md §10.7, which gives it this mount point.
# MANUAL: zfs create -o mountpoint=/mnt/nas/Immich nas/immich
#
# Its snapshots are the copy a wrong deletion is undone from (kluster's
# docs/physical/homelab-host.md §4). sanoid takes and prunes them and leaves
# alone a snapshot taken by hand. Every count is stated because the package's
# defaults keep 48 hourly ones.
AddPackage $FOREIGN sanoid
cat > "$(CreateFile /etc/sanoid/sanoid.conf)" <<'EOF'
[nas/immich]
	hourly = 0
	daily = 30
	monthly = 3
	yearly = 0
	autosnap = yes
	autoprune = yes
EOF
# MANUAL: the runbook's last step enables sanoid.timer, and it is declared here
# with that: before then it would snapshot a library that is half moved.
# SystemdEnable sanoid /usr/lib/systemd/system/sanoid.timer

# When sanoid last took one, for the exporter's textfile collector. sanoid exits
# 0 when a snapshot fails, so the age is the only thing that tells.
cat > "$(CreateFile /usr/local/bin/zfs-snapshot-age 755)" <<'EOF'
#!/bin/bash
# Usage: zfs-snapshot-age FILE DATASET
# Write the creation time of the newest snapshot sanoid took of DATASET to FILE,
# in Prometheus' text format, or 0 if there is none. If zfs fails, so does this,
# and FILE stays as it was.
set -euo pipefail
file=$1
dataset=$2
snapshots=$(zfs list -Hp -d 1 -t snapshot -o name,creation -s creation "$dataset")
newest=$(awk -F'\t' '$1 ~ /@autosnap_/ { t = $2 } END { print t + 0 }' <<<"$snapshots")
cat >"$file.new" <<METRICS
# HELP homelab_zfs_newest_snapshot_timestamp_seconds When sanoid took its newest snapshot of the dataset, 0 if it has none.
# TYPE homelab_zfs_newest_snapshot_timestamp_seconds gauge
homelab_zfs_newest_snapshot_timestamp_seconds{dataset="$dataset"} $newest
METRICS
mv "$file.new" "$file"
EOF
cat > "$(CreateFile /etc/systemd/system/zfs-snapshot-age.service)" <<'EOF'
[Unit]
Description=Read when the newest snapshot of nas/immich was taken

[Service]
Type=oneshot
ExecStart=/usr/local/bin/zfs-snapshot-age %t/zfs-snapshot-age/snapshots.prom nas/immich
User=node_exporter
RuntimeDirectory=zfs-snapshot-age
RuntimeDirectoryPreserve=yes
NoNewPrivileges=true
ProtectHome=true
ProtectSystem=strict
EOF
cat > "$(CreateFile /etc/systemd/system/zfs-snapshot-age.timer)" <<'EOF'
[Unit]
Description=Read when the newest snapshot of nas/immich was taken, every 15 minutes

[Timer]
# /run is empty after a boot.
OnBootSec=1min
OnCalendar=*:0/15

[Install]
WantedBy=timers.target
EOF
# MANUAL: enabled by the runbook too, once the dataset exists: the service fails
# without it.
# SystemdEnable --from-file /etc/systemd/system/zfs-snapshot-age.timer

# For hdparm
AddPackage hdparm

# Permission & Access

# Create a samba user group so the whole NAS can use one group
cat > "$(CreateFile /etc/sysusers.d/nas.conf)" <<EOF
g nas 10000
EOF

# Create access for Aetf
cat > "$(CreateFile /etc/sysusers.d/aetf-nas.conf)" <<EOF
m aetf nas
EOF

# Create access for Music Assistant
cat > "$(CreateFile /etc/sysusers.d/music_assistant.conf)" <<EOF
u! music_assistant - "Music Assistant Samba Access"
m music_assistant nas
EOF

# Create NFS setup
AddPackage nfs-utils # Support programs for Network File Systems
# 192.168.70.10 is the kluster worker VM on the cluster VLAN, scoped to
# that single host and reached through the host's own kvmbr1 leg.
# /mnt/nas/Immich is a dataset, which a client of /mnt/nas does not see into
# without a line of its own; the worker alone needs it. "mp" exports it only
# while it is mounted, and keeps a dataset that fails to mount at boot from
# holding back the whole NFS server.
cat > "$(CreateFile /etc/exports.d/nas.exports)" <<EOF
/mnt/nas 192.168.80.0/24(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=10000) 192.168.90.0/24(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=10000) 192.168.70.10(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=10000) fd1a:665f:8bcb::/48(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=10000)
/mnt/nas/Immich 192.168.70.10(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=10000,mp)
EOF
SystemdEnable nfs-utils /usr/lib/systemd/system/nfs-server.service
