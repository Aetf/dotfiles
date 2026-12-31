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
# Of this account only /etc files are managed here: sysusers creates users
# but never their homes, and the companion mechanism for those is tmpfiles.d —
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

# The storage of Home Assistant's disk image (homelab-host.md §1): a dedicated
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

# The worker's disks (homelab-host.md §1): the system disk and the pool
# disk, each a sparse raw file in a dataset of their own on the fast pool,
# under a refreservation of the two lengths and 1 %, so the guest's writes never meet a full pool
# (QEMU pauses a guest whose host is full). The libvirt pool `kluster-fast`
# is the dataset's volumes/ directory, which exists only while the dataset
# is mounted: with fast unmounted the pool and the worker do not start,
# rather than a new disk landing on the root filesystem. `direct=disabled`
# takes QEMU's O_DIRECT writes through the ARC: ZFS checksums a direct write
# and answers EIO when its buffer changed under way, which a guest's page
# cache allows, and the guest loses that write. Every other property is the
# pool's (16K records, lz4, sync=standard); nothing snapshots it. The
# directory is kluster's HOMELAB_VOLUMES_DIR.
# MANUAL: zfs create -o mountpoint=/var/lib/libvirt/kluster-fast -o refreservation=303G -o direct=disabled fast/kluster && install -d -m 0755 /var/lib/libvirt/kluster-fast/volumes

# The worker's GPU (homelab-host.md §3): the Arc A380's display function,
# bound to vfio-pci at boot for the worker's domain, which holds it as an
# unmanaged hostdev and does not start while another driver has it.
# `8086:56a5` is the identifier of `conventions.HOMELAB_GPU` in kluster, and
# the domain names the card by that constant's address: another card is a
# change here and there in the same sitting, and after any change of the
# host's cards the address is read again with `lspci -Dnn`.
#
# The bind is made in the initramfs, since early-kms.conf loads i915 there
# for the console on the iGPU: the soft dependency has vfio-pci take the
# card before i915 probes. xe names the card as well. dracut copies
# /etc/modprobe.d into the host-only image alone, so the file is installed
# by name and the fallback image binds the card too.
#
# A new initramfs carries it, and nothing changes before the next boot:
#   sudo dracut-install-uki
cat > "$(CreateFile /etc/modprobe.d/kluster-vfio.conf)" <<MODPROBE
options vfio-pci ids=8086:56a5
softdep i915 pre: vfio-pci
softdep xe pre: vfio-pci
MODPROBE
cat > "$(CreateFile /etc/dracut.conf.d/kluster-vfio.conf)" <<DRACUT
force_drivers+=" vfio_pci vfio vfio_iommu_type1 "
install_items+=" /etc/modprobe.d/kluster-vfio.conf "
DRACUT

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

# The host's readings for the cluster's monitoring (homelab-host.md §4):
# node_exporter, scraped over the cluster VLAN. The collectors are the ones
# the cluster's rules read and no others, each named because the defaults
# are off. The systemd collector reads the system manager alone.
AddPackage prometheus-node-exporter
# The host's own checks leave their results here for the textfile collector,
# written by the user that runs them. It outlives a reboot, so a check that
# stopped is read from the age of its file.
cat > "$(CreateFile /etc/tmpfiles.d/kluster-host-checks.conf)" <<TMPFILES
d /var/lib/host-checks 0755 aetf aetf -
TMPFILES
cat > "$(CreateFile /etc/conf.d/prometheus-node-exporter)" <<'CONF'
NODE_EXPORTER_ARGS="--web.systemd-socket --collector.disable-defaults --collector.btrfs --collector.zfs --collector.pressure --collector.systemd --collector.nvme --collector.textfile --collector.textfile.directory=/run/kernel-log-counter --collector.textfile.directory=/run/zfs-snapshot-age --collector.textfile.directory=/var/lib/host-checks"
CONF

# The exporter has no authentication, so it listens on the host's leg on the
# cluster VLAN and on no other address. The socket holds that listener and
# starts the exporter at the first scrape. The address and port are the ones
# kluster's conventions.homelab scrapes.
cat > "$(CreateFile /etc/systemd/system/prometheus-node-exporter.socket)" <<'UNIT'
[Unit]
Description=Prometheus exporter for machine metrics, on the cluster VLAN

[Socket]
ListenStream=192.168.70.2:9109
# The leg may get its address after sockets.target, and a failed bind is not
# retried.
FreeBind=yes

[Install]
WantedBy=sockets.target
UNIT
SystemdEnable --from-file /etc/systemd/system/prometheus-node-exporter.socket

# Two facts only the kernel's log holds, for the exporter's textfile
# collector: NVMe command timeouts, and OOM kills of the whole host. A memory
# cgroup's own kill is its workload's and is not counted, which is why
# node_vmstat_oom_kill does not serve here.
cat > "$(CreateFile /usr/local/bin/kernel-log-counter 755)" <<'EOF'
#!/bin/bash
# Usage: kernel-log-counter FILE
# Bring FILE, in Prometheus' text format, up to date with this boot's kernel
# log. FILE must not outlive the boot: its counts start with it.
#
# Each run adds what was logged since the last one, from the journal cursor
# FILE keeps in a comment. A recount of the whole boot would fall when the
# journal drops its oldest entries, and a counter that falls reads as a reset,
# so events long past would be reported again. Totals and cursor are replaced
# by one rename, so an interrupted run neither loses an event nor counts it
# twice.
set -euo pipefail
shopt -s nullglob
file=$1
last=/dev/null
if [[ -e $file ]]; then last=$file; fi
cursor=$(sed -n 's/^# cursor: //p' "$last")

# A controller's count is there, at 0, before its first timeout: an increase
# is read against an earlier value.
devices=(/sys/class/nvme/nvme*)
journalctl --dmesg --output=cat --show-cursor ${cursor:+--after-cursor="$cursor"} |
    awk -v devices="${devices[*]##*/}" -v cursor="$cursor" '
        BEGIN { n = split(devices, d, " "); for (i = 1; i <= n; i++) nvme[d[i]] = 0 }

        # The totals of the last run.
        FILENAME != "-" {
            if (split($1, label, "\"") == 3) nvme[label[2]] = $2
            else if (/^[^#]/) oom = $2
            next
        }

        /^nvme nvme[0-9]+: I\/O tag .* timeout, aborting/ { sub(/:$/, "", $2); nvme[$2]++ }
        /^Out of memory: Killed process / { oom++ }
        /^-- cursor: / { cursor = $3 }

        END {
            print "# HELP kernel_log_nvme_command_timeouts_total NVMe commands the kernel aborted on a timeout since boot."
            print "# TYPE kernel_log_nvme_command_timeouts_total counter"
            for (i in nvme) printf "kernel_log_nvme_command_timeouts_total{device=\"%s\"} %d\n", i, nvme[i]
            print "# HELP kernel_log_global_oom_kills_total Processes the kernel killed since boot because the host was out of memory, not a memory cgroup."
            print "# TYPE kernel_log_global_oom_kills_total counter"
            printf "kernel_log_global_oom_kills_total %d\n", oom
            print "# cursor: " cursor
        }
    ' "$last" - > "$file.new"
mv "$file.new" "$file"
EOF
cat > "$(CreateFile /etc/systemd/system/kernel-log-counter.service)" <<'UNIT'
[Unit]
Description=Count NVMe timeouts and global OOM kills in the kernel log

[Service]
Type=oneshot
ExecStart=/usr/local/bin/kernel-log-counter %t/kernel-log-counter/kernel-log.prom
# The exporter's account, with the group that reads the journal added here and
# not to the account, so the exporter itself cannot read it.
User=node_exporter
SupplementaryGroups=systemd-journal
# Kept between runs, for the exporter and the next run, and gone at a reboot,
# as the counts have to be.
RuntimeDirectory=kernel-log-counter
RuntimeDirectoryPreserve=yes
NoNewPrivileges=true
ProtectHome=true
ProtectSystem=strict
UNIT
cat > "$(CreateFile /etc/systemd/system/kernel-log-counter.timer)" <<'UNIT'
[Unit]
Description=Count NVMe timeouts and global OOM kills in the kernel log every minute

[Timer]
OnCalendar=minutely

[Install]
WantedBy=timers.target
UNIT
SystemdEnable --from-file /etc/systemd/system/kernel-log-counter.timer
