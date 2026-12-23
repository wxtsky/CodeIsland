#!/usr/bin/env python3
"""Copies the remote hook, stripping the relay's keepalive spaces from replies."""
import pathlib
import sys

OLD = 'response = b"".join(chunks)\n'
NEW = 'response = b"".join(chunks).strip()\n'

source = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
if source.count(OLD) != 1:
    sys.exit("patch-hook: the reply line in the remote hook has changed")
pathlib.Path(sys.argv[2]).write_text(source.replace(OLD, NEW), encoding="utf-8")
