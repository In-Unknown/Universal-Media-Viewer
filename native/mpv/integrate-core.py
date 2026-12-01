"""Legacy entry point: the core is now tracked and edited directly."""
from pathlib import Path
source = Path(__file__).resolve().parents[2] / "src/core"
if not (source / "meson.build").is_file():
    raise SystemExit("Missing tracked src/core; restore it from Git.")
print("Core is already integrated in src/core. No files were overwritten.")
