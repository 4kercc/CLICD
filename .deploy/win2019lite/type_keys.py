#!/usr/bin/env python3
"""Type a string into a libvirt domain through QEMU's send-key.

vncdotool's RFB key events did not reach this guest, but `virsh send-key` does.
Each character is mapped to the Linux key name QEMU expects; shifted characters
are sent as a two-key combo.

Usage: type_keys.py <domain> <text> [--delay 0.02]
"""
import subprocess
import sys
import time

SHIFTED = {
    ":": ["KEY_LEFTSHIFT", "KEY_SEMICOLON"],
    "*": ["KEY_LEFTSHIFT", "KEY_8"],
    '"': ["KEY_LEFTSHIFT", "KEY_APOSTROPHE"],
    "_": ["KEY_LEFTSHIFT", "KEY_MINUS"],
    "+": ["KEY_LEFTSHIFT", "KEY_EQUAL"],
    "(": ["KEY_LEFTSHIFT", "KEY_9"],
    ")": ["KEY_LEFTSHIFT", "KEY_0"],
    "!": ["KEY_LEFTSHIFT", "KEY_1"],
    "|": ["KEY_LEFTSHIFT", "KEY_BACKSLASH"],
}

PLAIN = {
    " ": "KEY_SPACE",
    "\\": "KEY_BACKSLASH",
    "/": "KEY_SLASH",
    "-": "KEY_MINUS",
    "=": "KEY_EQUAL",
    ".": "KEY_DOT",
    ",": "KEY_COMMA",
    ";": "KEY_SEMICOLON",
    "'": "KEY_APOSTROPHE",
    "[": "KEY_LEFTBRACE",
    "]": "KEY_RIGHTBRACE",
    "(": "KEY_9",
}

domain = sys.argv[1]
text = sys.argv[2]
delay = 0.02
if "--delay" in sys.argv:
    delay = float(sys.argv[sys.argv.index("--delay") + 1])


def send(*names):
    subprocess.run(
        ["virsh", "send-key", domain, "--holdtime", "25"] + list(names),
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )


for ch in text:
    if ch.isalpha():
        name = "KEY_" + ch.upper()
    elif ch.isdigit():
        name = "KEY_" + ch
    elif ch in SHIFTED:
        send(*SHIFTED[ch])
        time.sleep(delay)
        continue
    elif ch in PLAIN:
        name = PLAIN[ch]
    else:
        print("skip unsupported character %r" % ch, file=sys.stderr)
        continue
    send(name)
    time.sleep(delay)

print("typed %d characters" % len(text))
