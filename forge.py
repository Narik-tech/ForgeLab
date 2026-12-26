#!/usr/bin/env python3
"""Run from this directory or pass --path to another installed project."""
import sys
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent / 'addons/forge_lab/cli'))
from main import main

if __name__ == '__main__':
    main()
