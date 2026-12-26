# Homelab specific kvm settings, pulled out to separated file due to complexity

## We don't want the default NAT network, and we don't install dependencies for
## it anyway. Tell pacman to not extract it
cat >$(CreateFile /etc/pacman.d/confs/no-libvirt-default-net.conf) <<EOF
# No libvirt default NAT network as we don't install its dependencies anyway.
[options]
NoExtract = etc/libvirt/qemu/networks/default.xml
EOF

## HAOS domain (UUID 5e10948c-8934-4239-849c-b6b9104bfe3f). This declaration
## is the domain's single owner: the kluster physical stack deliberately does
## not manage libvirt domains (RFC-002 §13), so nothing else defines it.
## The disk image lives under the nodatacow subvolume /var/lib/libvirt/kluster
## (created by tmpfiles, see roles/kluster-host.bash). Recreation on a fresh
## host = `virsh define` of this file. Intentional changes go through
## `virsh edit` first, then are captured back here.
## The PCI hostdevs name host bus addresses, and those follow the slot layout:
## moving or adding a card renumbers the buses. The hostdevs are managed='yes'
## and the domain autostarts, so a stale address makes libvirt detach whatever
## host device now sits there (after the 2026-10 slot move, the old WiFi
## address was the SAS HBA). Recheck them with `lspci` after any card change,
## before libvirt starts.
CopyFile /etc/libvirt/qemu/haos.xml 600
## Autostart
CreateLink /etc/libvirt/qemu/autostart/haos.xml /etc/libvirt/qemu/haos.xml

## Guest lifecycle at host power-off: shut guests down, never suspend. A
## managed save is impossible for haos — its PCI hostdevs fail VFIO migration
## init (`migration is not supported in kernel`) — so under the suspend policy
## it is killed when libvirtd stops. The worker carries the A380 as a hostdev
## and fails the same way, and a restored guest keeps the clock of the save
## point, which Talos does not resync (kluster-ops#947). A shutdown
## gives both an ACPI stop and a cold boot with the host's clock.
## The guests are stopped side by side, since each may take up to
## SHUTDOWN_TIMEOUT (300 s) and one that hangs would hold up the other.
cat >$(CreateFile /etc/conf.d/libvirt-guests) <<EOF
ON_SHUTDOWN="shutdown"
PARALLEL_SHUTDOWN=2
EOF
## The unit is ordered after libvirtd.socket alone, so a power-off stops the
## daemon at the same moment, and guests the script cannot ask for are skipped
## and then killed. Ordered after the service, the script runs first.
cat >"$(CreateFile /etc/systemd/system/libvirt-guests.service.d/after-libvirtd.conf)" <<'EOF'
[Unit]
After=libvirtd.service
EOF
SystemdEnable libvirt /usr/lib/systemd/system/libvirt-guests.service
