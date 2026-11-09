#!/bin/bash
# Point a panel-created KVM instance at the Windows Server 2019 master image.
#
#   w2019-clone.sh <container-id> [disk-size-GB]     # default 30G
#
# The master is a fully installed, RDP-enabled Windows 2019 (30 GB layout), so the
# instance disk becomes a qcow2 overlay on it instead of an empty disk waiting for
# an installer. CLICD's Windows XML attaches an install ISO, virtio-win and an
# unattend CD; none of that applies to a pre-installed master (the install ISO is
# not even bootable), so they are removed and the disk becomes the only device.
set -e

ID="${1:?usage: w2019-clone.sh <container-id> [disk-size-GB]}"
SIZE="${2:-30}"
MASTER=/var/lib/clicd/images/kvm/custom-kvm-9dd43c797d.qcow2
D=/var/lib/clicd/kvm/instances/vm-$ID

[ -d "$D" ] || { echo "no such instance directory: $D" >&2; exit 1; }
[ -f "$MASTER" ] || { echo "master image missing: $MASTER" >&2; exit 1; }

virsh destroy "vm-$ID" >/dev/null 2>&1 || true
sleep 1

if [ -f "$D/disk.qcow2" ]; then
    mv "$D/disk.qcow2" "/root/empty-vm${ID}-$(date +%s).qcow2"
fi
qemu-img create -f qcow2 -F qcow2 -b "$MASTER" "$D/disk.qcow2" "${SIZE}G" >/dev/null
chmod 644 "$D/disk.qcow2"

for cd in custom-kvm-770d5fc03f.iso virtio-win.iso unattend.iso; do
    python3 /root/strip_cd.py "$D/domain.xml" "$cd" >/dev/null 2>&1 || true
done
python3 /root/boot_order.py "$D/domain.xml" nonexistent.iso >/dev/null 2>&1 || true

# Redefine from the live domain so the uuid matches what libvirt already knows;
# defining CLICD's file directly fails with a uuid/name conflict.
if virsh dumpxml "vm-$ID" > "/tmp/vm${ID}-live.xml" 2>/dev/null && [ -s "/tmp/vm${ID}-live.xml" ]; then
    for cd in custom-kvm-770d5fc03f.iso virtio-win.iso unattend.iso; do
        python3 /root/strip_cd.py "/tmp/vm${ID}-live.xml" "$cd" >/dev/null 2>&1 || true
    done
    python3 /root/boot_order.py "/tmp/vm${ID}-live.xml" nonexistent.iso >/dev/null 2>&1 || true
    virsh define "/tmp/vm${ID}-live.xml" >/dev/null
    cp "/tmp/vm${ID}-live.xml" "$D/domain.xml"
fi

virsh start "vm-$ID" >/dev/null
echo "vm-$ID -> Windows 2019 master on a ${SIZE}G overlay; booting"
