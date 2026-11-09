#!/bin/bash
# libvirt 9.0 adds a blanket  `oifname "<bridge>" reject`  to the LIBVIRT_FWI
# chain when it (re)applies a NAT network's rules. Depending on the order the
# rules land in, that reject can end up *before* the trailing blanket accept and
# then every new inbound connection to the guests is answered with a TCP RST —
# RDP/SSH from outside look like "connection refused" while host-side tests from
# 192.168.122.1 (LocalSubnet) still work, which makes it look like a guest
# firewall problem.
#
# This hook runs after libvirt (re)configures a network and simply drops that
# reject rule again. It is idempotent and never fails the hook chain.

if [ "$1" != "default" ]; then
    exit 0
fi

for handle in $(nft -a list chain ip filter LIBVIRT_FWI 2>/dev/null \
    | awk '/oifname "virbr0"/ && /reject/ { for (i = 1; i <= NF; i++) if ($i == "handle") print $(i + 1) }'); do
    nft delete rule ip filter LIBVIRT_FWI handle "$handle" 2>/dev/null
    logger -t clicd-net-hook "removed LIBVIRT_FWI reject rule handle=$handle (blocks all inbound to guests)"
done

exit 0
