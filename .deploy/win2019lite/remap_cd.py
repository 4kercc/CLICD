#!/usr/bin/env python3
"""Put specific ISO files on fixed IDE targets.

SeaBIOS boots the CD at IDE primary-master reliably; with several CD-ROMs the
secondary-channel secondary device can fail with "Could not read from CDROM
(code 0004)" before any boot code runs. This moves the JSON pair
(source-substring -> target) given on the command line onto known IDE slots.
"""
import re
import sys

path = sys.argv[1]
pairs = []
for arg in sys.argv[2:]:
    needle, target = arg.split("=", 1)
    pairs.append((needle, target))

with open(path, encoding="utf-8") as fh:
    xml = fh.read()


def fix(match):
    block = match.group(0)
    for needle, target in pairs:
        if needle in block:
            block = re.sub(
                r"<target dev='[^']*' bus='[^']*'/>",
                "<target dev='%s' bus='ide'/>" % target,
                block,
            )
    return block


xml = re.sub(r"<disk .*?</disk>", fix, xml, flags=re.S)
with open(path, "w", encoding="utf-8") as fh:
    fh.write(xml)
print("remapped", len(pairs), "device(s)")
