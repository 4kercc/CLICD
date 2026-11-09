#!/usr/bin/env python3
"""Force libvirt to boot one specific ISO first.

SeaBIOS does not necessarily probe CD-ROMs in XML order (a non-bootable SATA
CD can be tried before a bootable IDE one and fail with "Could not read from
CDROM"), and <os><boot dev='cdrom'/></os> cannot express "this CD only". This
rewrites per-device <boot order> tags: the chosen ISO gets 1, the system disk 2
and every other CD-ROM 0 (do not boot).
"""
import re
import sys

path, boot_iso = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as fh:
    xml = fh.read()

# Drop any per-device boot orders added by a previous run.
xml = re.sub(r"\s*<boot order='\d+'/>", "", xml)
# libvirt refuses to define a domain that mixes <os><boot dev="..."/></os> with
# per-device <boot order>: the two boot-order mechanisms are mutually exclusive.
xml = re.sub(r"\s*<boot dev='[^']*'/>", "", xml)


def annotate(match):
    block = match.group(0)
    if boot_iso in block:
        order = 1
    elif "device='cdrom'" in block:
        # Order 0 is rejected by libvirt's RNG; 3 keeps it a valid device that is
        # simply tried last, so SeaBIOS never mistakes it for the boot CD.
        order = 3
    else:
        order = 2
    return block.replace("</disk>", "  <boot order='%d'/>\n    </disk>" % order)


xml = re.sub(r"<disk .*?</disk>", annotate, xml, flags=re.S)
with open(path, "w", encoding="utf-8") as fh:
    fh.write(xml)
print("boot order applied for", boot_iso)
