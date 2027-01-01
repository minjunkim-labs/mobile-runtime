#!/usr/bin/env python3
"""Print the Homebrew formula that builds Runstir.app from one exact commit."""

from pathlib import Path
import runpy
import sys

root = Path(__file__).resolve().parent.parent
if len(sys.argv) != 3:
    sys.exit("Usage: scripts/render-app-formula.py <version, e.g. 0.1.0-beta.1> <40-character source SHA>")
version, source_sha = sys.argv[1:]
try:
    runpy.run_path(str(root / "scripts/validate-release-input.py"))["validate_inputs"](version, source_sha)
except ValueError as error:
    sys.exit(str(error))
formula = (root / "packaging/runstir-app.rb.template").read_text()
print(formula.replace("@VERSION@", version).replace("@SOURCE_SHA@", source_sha), end="")
