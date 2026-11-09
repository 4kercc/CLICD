#!/bin/bash
# Provision a panel-created KVM instance from the Windows 2019 master, with a
# random Administrator password injected before the first boot.
#
#   w2019-provision.sh <container-id> [disk-GB]        # default 30G
#
# How the password gets in without touching the GUI: the master boots with
# AutoAdminLogon as Administrator (its own password stays valid for that first
# logon), and this script drops C:\clicd-firstboot.cmd plus a RunOnce entry into
# the *offline* disk. At the first logon RunOnce runs the script, which sets the
# random password, stores it as the new DefaultPassword and removes both itself
# and the RunOnce key, so every later boot uses the generated password.
set -euo pipefail

# `set -e` exits silently; make any unexpected failure say where it happened so
# the MCP caller gets something actionable instead of an empty stderr.
trap 'rc=$?; echo "provisioning failed at line ${LINENO} (exit ${rc})" >&2' ERR

ID="${1:?usage: w2019-provision.sh <container-id> [disk-GB]}"
SIZE="${2:-30}"
MASTER=/var/lib/clicd/images/kvm/custom-kvm-9dd43c797d.qcow2
D=/var/lib/clicd/kvm/instances/vm-$ID
NBD=/dev/nbd2

[ -d "$D" ] || { echo "no such instance directory: $D" >&2; exit 1; }
[ -f "$MASTER" ] || { echo "master image missing: $MASTER" >&2; exit 1; }

# The panel answers the create call before its task queue has actually built the
# disk and defined the domain, so wait for both instead of racing them.
for _ in $(seq 1 60); do
    virsh dominfo "vm-$ID" >/dev/null 2>&1 && [ -f "$D/disk.qcow2" ] && break
    sleep 2
done
virsh dominfo "vm-$ID" >/dev/null 2>&1 || { echo "domain vm-$ID was never defined" >&2; exit 1; }
[ -f "$D/disk.qcow2" ] || { echo "instance disk never appeared: $D/disk.qcow2" >&2; exit 1; }

# cmd.exe- and registry-safe characters only (no " % ^ & | < >).
# `head -c` closes the pipe early, which SIGPIPEs tr; under `set -o pipefail`
# that would abort the whole script, so the pipeline runs in a subshell with
# pipefail switched off.
rand() { ( set +o pipefail; LC_ALL=C tr -dc "$1" </dev/urandom | head -c "$2" ); }
PASS="$(rand 'A-Za-z' 8)$(rand '0-9' 4)-$(rand 'a-z0-9' 4).$(rand '0-9' 4)"

# Record the password before the long boot/wait section: if this run is
# interrupted after the guest has already switched to it, the credential would
# otherwise be lost and only a full re-provision could recover the instance.
{
    echo "instance : w2019 (container ID ${ID}, vm-${ID})"
    echo "rdp      : -"
    echo "guest    : -"
    echo "user     : Administrator"
    echo "password : ${PASS}"
} > "/root/w2019-${ID}.info"

virsh destroy "vm-$ID" >/dev/null 2>&1 || true
sleep 1

if [ -f "$D/disk.qcow2" ]; then
    mv "$D/disk.qcow2" "/root/empty-vm${ID}-$(date +%s).qcow2"
fi
qemu-img create -f qcow2 -F qcow2 -b "$MASTER" "$D/disk.qcow2" "${SIZE}G" >/dev/null
chmod 644 "$D/disk.qcow2"

# --- inject the first-logon script and its RunOnce hook, offline -------------
qemu-nbd --disconnect "$NBD" >/dev/null 2>&1 || true
sleep 1
qemu-nbd --connect="$NBD" "$D/disk.qcow2"
sleep 2
mkdir -p /mnt/prov
if ! mount -o rw "${NBD}p1" /mnt/prov 2>/dev/null; then
    echo "could not mount the overlay read-write" >&2
    qemu-nbd --disconnect "$NBD" >/dev/null 2>&1 || true
    exit 1
fi

cat > /mnt/prov/clicd-firstboot.cmd <<EOF
@echo off
net user Administrator "$PASS"
reg add "HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon" /v DefaultPassword /t REG_SZ /d "$PASS" /f
reg delete "HKLM\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\RunOnce" /v clicdFirstBoot /f >nul 2>&1
del /q C:\\clicd-firstboot.cmd
EOF

# hivexsh wants two input lines per value: the value name, then "type:data".
hivexsh -w /mnt/prov/Windows/System32/config/SOFTWARE >/dev/null <<'HIVE'
cd \Microsoft\Windows\CurrentVersion\RunOnce
setval 1
clicdFirstBoot
string:cmd.exe /c C:\clicd-firstboot.cmd
commit
HIVE

# read it back before booting: a silently failed hivexsh write would leave the
# instance on the master's password, which is worse than failing loudly.
if ! hivexget /mnt/prov/Windows/System32/config/SOFTWARE 'Microsoft\Windows\CurrentVersion\RunOnce' 2>/dev/null | grep -q clicd-firstboot; then
    echo "RunOnce injection failed; aborting" >&2
    umount /mnt/prov
    qemu-nbd --disconnect "$NBD" >/dev/null 2>&1 || true
    exit 1
fi

umount /mnt/prov
qemu-nbd --disconnect "$NBD" >/dev/null 2>&1 || true

# --- keep only the disk device and boot it -----------------------------------
for cd in custom-kvm-770d5fc03f.iso virtio-win.iso unattend.iso; do
    python3 /root/strip_cd.py "$D/domain.xml" "$cd" >/dev/null 2>&1 || true
done
python3 /root/boot_order.py "$D/domain.xml" nonexistent.iso >/dev/null 2>&1 || true

if virsh dumpxml "vm-$ID" > "/tmp/vm${ID}-live.xml" 2>/dev/null && [ -s "/tmp/vm${ID}-live.xml" ]; then
    for cd in custom-kvm-770d5fc03f.iso virtio-win.iso unattend.iso; do
        python3 /root/strip_cd.py "/tmp/vm${ID}-live.xml" "$cd" >/dev/null 2>&1 || true
    done
    python3 /root/boot_order.py "/tmp/vm${ID}-live.xml" nonexistent.iso >/dev/null 2>&1 || true
    virsh define "/tmp/vm${ID}-live.xml" >/dev/null
    cp "/tmp/vm${ID}-live.xml" "$D/domain.xml"
fi

# The panel DNATs the RDP port to the IP it recorded for the instance, while the
# guest gets its address over DHCP. Pin the MAC to that same address before the
# first boot, otherwise a different lease makes the port mapping point nowhere.
# The address is written by the panel's own create task, so poll for it.
panelfield() {
    python3 - "$ID" "$1" <<'PY'
import sqlite3
import sys

conn = sqlite3.connect("file:/root/.clicd/config.db?mode=ro", uri=True)
row = conn.execute("select ip, ssh_port from containers where id=?", (int(sys.argv[1]),)).fetchone()
if row:
    print((row[0] if sys.argv[2] == "ip" else row[1]) or "")
PY
}

PANEL_IP=""
for _ in $(seq 1 30); do
    PANEL_IP=$(panelfield ip)
    [ -n "$PANEL_IP" ] && break
    sleep 2
done
MAC=$(virsh dumpxml "vm-$ID" 2>/dev/null | grep -oE "mac address='[^']+'" | head -1 | cut -d"'" -f2)
if [ -n "$PANEL_IP" ] && [ -n "$MAC" ]; then
    virsh net-update default add ip-dhcp-host \
        "<host mac='${MAC}' name='vm-${ID}' ip='${PANEL_IP}'/>" --live --config >/dev/null 2>&1 || true
fi

virsh start "vm-$ID" >/dev/null

# --- wait for the guest and print the handover info --------------------------
NOTIFY="${3:-1}"

# Token/chat live in the panel's own telegram settings, so the script does not
# carry a second copy of the credentials.
notify_telegram() {
    [ "$NOTIFY" = "0" ] && return 0
    local creds token chat
    creds=$(python3 - <<'PY'
import json
import sqlite3

conn = sqlite3.connect("file:/root/.clicd/config.db?mode=ro", uri=True)
for key, value in conn.execute("select key, value from app_meta"):
    if "telegram" not in key.lower():
        continue
    try:
        cfg = json.loads(value)
    except Exception:
        continue
    if isinstance(cfg, dict) and cfg.get("enabled") and cfg.get("bot_token") and cfg.get("admin_chat_ids"):
        print(cfg["bot_token"], cfg["admin_chat_ids"][0])
        break
PY
)
    [ -n "$creds" ] || return 0
    token=$(echo "$creds" | awk '{print $1}')
    chat=$(echo "$creds" | awk '{print $2}')
    # parse_mode=HTML so the values are <code> entities: one tap on them copies
    # the text in every Telegram client, which is how the password gets used.
    resp=$(curl -s -m 15 "https://api.telegram.org/bot${token}/sendMessage" \
        --data-urlencode "chat_id=${chat}" \
        --data-urlencode "parse_mode=HTML" \
        --data-urlencode "disable_web_page_preview=true" \
        --data-urlencode "text=$1" 2>&1) || true
    echo "$(date -Is) instance=${ID} ${resp}" >>/var/log/w2019-notify.log
}

GUEST_IP=""
for _ in $(seq 1 40); do
    sleep 5
    GUEST_IP=$(virsh domifaddr "vm-$ID" 2>/dev/null | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -1 || true)
    [ -n "$GUEST_IP" ] && break
done

# The panel's management port IS the host port that maps to guest 3389 for
# Windows VMs, so take it straight from the database; fall back to the iptables
# DNAT rule only if that is somehow empty.
PANEL_IP=$(panelfield ip)
HOST_PORT=""
for _ in $(seq 1 15); do
    HOST_PORT=$(panelfield ssh_port)
    [ -n "$HOST_PORT" ] && break
    sleep 2
done
if [ -z "$HOST_PORT" ]; then
    RDP_RULES=$(iptables -t nat -S 2>/dev/null | grep "clicd-c${ID}-any-" || true)
    HOST_PORT=$(echo "$RDP_RULES" | grep -- "--to-destination ${PANEL_IP:-$GUEST_IP}:3389" \
        | grep -oE -- "--dport [0-9]+" | head -1 | awk '{print $2}' || true)
    [ -n "$HOST_PORT" ] || HOST_PORT=$(echo "$RDP_RULES" | grep -- ":3389" \
        | grep -oE -- "--dport [0-9]+" | head -1 | awk '{print $2}' || true)
fi
HOST_IP=$(ip -4 -o addr show scope global | awk '{print $4}' | cut -d/ -f1 | head -1 || true)

# The RunOnce script fires a few seconds after the autologon, so give the guest
# time to finish before telling anyone the password is live.
sleep 45

{
    echo "instance : w2019 (container ID ${ID}, vm-${ID})"
    echo "rdp      : ${HOST_IP}:${HOST_PORT}"
    echo "guest    : ${GUEST_IP}:3389"
    echo "user     : Administrator"
    echo "password : ${PASS}"
} | tee "/root/w2019-${ID}.info"

notify_telegram "🖥 Windows Server 2019 已就绪 (ID ${ID} / vm-${ID})
RDP   : <code>${HOST_IP}:${HOST_PORT}</code>
用户  : <code>Administrator</code>
密码  : <code>${PASS}</code>"
