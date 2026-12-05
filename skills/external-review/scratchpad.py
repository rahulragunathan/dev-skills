#!/usr/bin/env python3
"""Stub: today's behaviour, so the new tests go red for their named reasons."""
import os
import shutil
import sys

if sys.argv[1] == "ensure":
    if not os.path.isdir(sys.argv[2]):
        os.makedirs(sys.argv[2], 0o700)
elif sys.argv[1] == "remove":
    shutil.rmtree(sys.argv[2])
