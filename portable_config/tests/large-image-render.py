"""Compatibility entry point: use the independent source oracle.

The previous same-reader / same-linear-output reference could reproduce the
implementation's color error and is deliberately no longer an acceptance test.
"""
import runpy
from pathlib import Path
runpy.run_path(str(Path(__file__).with_name('large-image-oracle.py')),run_name='__main__')
