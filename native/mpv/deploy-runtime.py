"""Stage a verified core for packaging. Does not deploy or modify source files."""
import os, shutil, subprocess, sys
from runtime_artifact import ROOT, STAGE, RUNTIME, validate

def main():
    manifest = validate()
    RUNTIME.mkdir(parents=True, exist_ok=True)
    for item in manifest["files"]:
        name = item["name"]
        target = RUNTIME / name
        temporary = target.with_suffix(target.suffix + ".new")
        shutil.copy2(STAGE / name, temporary)
        os.replace(temporary, target)
    subprocess.run([sys.executable, str(ROOT / "release/build_app_icon.py")], cwd=ROOT, check=True)
    print("Verified core staged in build/runtime; source checkout is not a player installation.")
if __name__ == "__main__":
    main()
