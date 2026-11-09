#!/usr/bin/env python3
"""Remove the cdrom <disk> block that points at a given file from a libvirt
domain XML, so Windows first-boot cannot pick an answer file off that CD."""
import re
import sys

path = sys.argv[1]
needle = sys.argv[2]
with open(path, encoding="utf-8") as fh:
    xml = fh.read()

blocks = re.findall(r"[ \t]*<disk type='file' device='cdrom'>.*?</disk>\n?", xml, re.S)
removed = 0
for block in blocks:
    if needle in block:
        xml = xml.replace(block, "")
        removed += 1

if removed:
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(xml)

print(f"removed {removed} cdrom block(s) referencing {needle}")
