"""Core build artifact contract; never writes into the source tree."""
import hashlib, json
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
STAGE = ROOT / "build/native/core-scene-build-runtime"
RUNTIME = ROOT / "build/runtime"
REQUIRED_TESTS = {"test-scene-core", "test-scene-color", "test-viewer-scenes", "test-scene-transitions", "test-compositor", "test-viewer-ui", "test-viewer-ui --scroll-only", "test-zoom-cadence", "test-info-switch-cadence", "test-startup-focus", "test-maximized-workarea"}
def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()
def validate():
    manifest_file = STAGE / "runtime-manifest.json"
    manifest = json.loads(manifest_file.read_text(encoding="utf-8-sig"))
    validation = json.loads((STAGE / "validation.json").read_text(encoding="utf-8"))
    if validation["executable_sha256"] != sha(STAGE / "mpv.exe") or validation["manifest_sha256"] != sha(manifest_file):
        raise RuntimeError("Core build changed since verification")
    if not REQUIRED_TESTS.issubset({item["test"] for item in validation["tests"]}):
        raise RuntimeError("Core integration verification is incomplete")
    sources = STAGE / "source-files.json"
    if sha(sources) != manifest["source_tree_sha256"]:
        raise RuntimeError("Source manifest was modified")
    expected = json.loads(sources.read_text(encoding="utf-8"))
    actual = {p.relative_to(ROOT / "src/core").as_posix(): sha(p) for p in (ROOT / "src/core").rglob("*") if p.is_file() and ".git" not in p.parts}
    if actual != expected:
        raise RuntimeError("Core source differs from compiled source; rebuild before packaging")
    for item in manifest["files"]:
        name = item["name"]
        if Path(name).name != name or Path(name).suffix.lower() not in {".exe", ".dll"}:
            raise RuntimeError("Unsafe runtime manifest filename")
        if sha(STAGE / name) != item["sha256"]:
            raise RuntimeError("Core runtime dependency differs from manifest: " + name)
    return manifest

def baseline_executable():
    """Optional historical comparison; a fresh checkout uses this build's legacy presentation."""
    state_file = ROOT / ".local-recovery/native-presentation/current.json"
    if state_file.is_file():
        state = json.loads(state_file.read_text(encoding="utf-8"))
        candidate = (ROOT / state["backup"] / "mpv.exe").resolve()
        if candidate.is_relative_to(ROOT) and candidate.is_file():
            return candidate
    print("No historical runtime: comparing against this build with native scenes disabled", flush=True)
    return STAGE / "mpv.exe"
