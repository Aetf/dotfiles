# Software defined radio: HackRF One, used by ~/hackrf-proxy to bridge the
# 315 MHz fireplace remote into Home Assistant.

AddPackage hackrf # Driver for HackRF, allowing general purpose software defined radio (SDR)

# The hackrf package ships /usr/lib/udev/rules.d/53-hackrf.rules, which grants
# access with TAG+="uaccess" alone. That is an ACL handed out by logind to a
# user with an active local seat, so on a headless box reached over SSH nothing
# is granted and the node stays root:root 0664 — readable but not writable, so
# the radio cannot be opened. Supplement the packaged rule rather than masking
# it, so new device ids keep coming from the package; a higher-numbered file
# wins for MODE and GROUP.
cat >$(CreateFile /etc/udev/rules.d/60-hackrf-access.rules) <<'EOF'
# Supplements the hackrf package's 53-hackrf.rules, which only sets uaccess and
# therefore grants nothing over SSH. Device ids are kept in sync with that file.
ATTR{idVendor}=="1d50", ATTR{idProduct}=="6089", MODE="0660", GROUP="wheel"
ATTR{idVendor}=="1d50", ATTR{idProduct}=="604b", MODE="0660", GROUP="wheel"
ATTR{idVendor}=="1d50", ATTR{idProduct}=="cc15", MODE="0660", GROUP="wheel"
# NXP DFU bootloader, for firmware recovery
ATTR{idVendor}=="1fc9", ATTR{idProduct}=="000c", MODE="0660", GROUP="wheel"
EOF
