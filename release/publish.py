"""Publish a Windows release from main, or resume an interrupted publication."""
import argparse
import json
import msvcrt
import re
import subprocess
import sys
import zipfile
from pathlib import Path

import build_app_icon
import build_release as build
import deploy_local
import release_cleanup as cleanup

ROOT = build.ROOT
VERSION = ROOT / "release/VERSION"
ICONS = ROOT / "release/assets/app-icons"
PENDING = build.DIST / ".pending-release.json"


def git(*args, message=None):
    result = subprocess.run(["git", *args], cwd=ROOT, check=True, input=message,
                            stdout=subprocess.PIPE, encoding="utf-8")
    return result.stdout.strip()


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


STAGES = ("beta", "alpha", "gamma")
BUMPS = ("major", "minor", "patch")


def version_key(version):
    match = re.fullmatch(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(beta|alpha|gamma)?", version)
    if not match:
        raise ValueError("Expected major.minor.patch with an optional beta, alpha or gamma suffix")
    stage = match[4]
    return (*map(int, match.groups()[:3]), STAGES.index(stage) if stage else len(STAGES))


def next_version(version, kind):
    major, minor, patch, stage = version_key(version)
    if stage < len(STAGES):
        base = f"{major}.{minor}.{patch}"
        if kind == "stable":
            return base
        if stage + 1 < len(STAGES) and kind == STAGES[stage + 1]:
            return base + kind
        raise ValueError("Advance beta -> alpha -> gamma, or promote with stable")
    if kind == "beta":
        return f"{major}.{minor}.{patch + 1}beta"
    if kind not in BUMPS:
        raise ValueError("Start a preview with beta, or publish a normal major/minor/patch release")
    numbers = [major, minor, patch]
    part = BUMPS.index(kind)
    numbers[part] += 1
    return ".".join(map(str, numbers[:part + 1] + [0] * (2 - part)))


def next_icon(indices, current):
    return indices[(indices.index(current) + 1) % len(indices)]


def choose_version(base, kind=None, explicit=None):
    if explicit is None:
        return next_version(base, kind)
    if kind is not None:
        raise ValueError("Choose a release type or an explicit version, not both")
    if version_key(explicit) <= version_key(base):
        raise ValueError("Explicit release version must be newer than the current version")
    return explicit


def begin(kind, message, explicit=None, deploy=True):
    base = VERSION.read_text().strip()
    target = choose_version(base, kind, explicit)
    git("fetch", "--tags", "origin", "main")
    git("merge-base", "--is-ancestor", "FETCH_HEAD", "HEAD")
    if git("tag", "--list", "v" + target) or not git("tag", "--list", "v" + base):
        raise RuntimeError("Check release/VERSION against the existing tags")
    git("merge-base", "--is-ancestor", "v" + base, "HEAD")
    versions = []
    for tag in git("tag", "--list", "v*").splitlines():
        try:
            versions.append((version_key(tag[1:]), tag[1:]))
        except ValueError:
            continue
    if max(versions)[1] != base:
        raise RuntimeError("release/VERSION differs from the latest version tag")
    stable = max(entry for entry in versions if entry[0][-1] == len(STAGES))[1]
    icon = read_json(ICONS / "current.json")["index"]
    if version_key(target)[0] > version_key(base)[0]:
        indices = sorted(int(p.stem) for p in ICONS.glob("*.svg") if p.stem.isdecimal())
        icon = next_icon(indices, icon)
    state = dict(stable=stable, base=base, version=target, kind=kind or "explicit", deploy=deploy, message=message, icon=icon,
                 parent=git("rev-parse", "HEAD"), repo=build.repository())
    cleanup.write_json(PENDING, state)
    return state


def prepare_commit(s):
    head = git("rev-parse", "HEAD")
    if head == s["parent"]:
        if version_key(s["version"])[0] > version_key(s["base"])[0]:
            build_app_icon.build(s["icon"], False, icon_only=True)
        if version_key(s["version"])[-1] == len(STAGES):
            # Keep the README downloads on the last stable version during previews.
            for file in [ROOT / "README.md", ROOT / ".github/ISSUE_TEMPLATE/bug.yml"]:
                pattern = rb"(?<![\d.])" + re.escape(s["stable"].encode()) + rb"(?!\d|\.\d)"
                file.write_bytes(re.sub(pattern, s["version"].encode(), file.read_bytes()))
        VERSION.write_text(s["version"] + "\n", encoding="ascii")
        git("add", "-A", "--", ".")
        git("diff", "--cached", "--check")
        s["tree"] = git("write-tree")
        cleanup.write_json(PENDING, s)
        git("commit", "--quiet", "-F", "-", message=s["message"])
        head = git("rev-parse", "HEAD")
    if (git("rev-parse", "HEAD^") != s["parent"] or git("rev-parse", "HEAD^{tree}") != s.get("tree")
            or git("log", "-1", "--format=%B") != s["message"] or git("status", "--porcelain")):
        raise RuntimeError("Release snapshot changed; inspect main before resuming")
    if VERSION.read_text().strip() != s["version"]:
        raise RuntimeError("Release version differs from the source snapshot")
    return head


def artifacts(s, commit, output):
    paths = [output / name for name in cleanup.filenames(s["version"])]
    sums = paths[-1]
    if not sums.exists():
        subprocess.run([sys.executable, str(ROOT / "release/build_release.py"), "--version", s["version"],
                        "--output", str(output), "--force"], cwd=ROOT, check=True)
    hashes = {path.name: build.sha256(path) for path in paths}
    expected = {p.name: hashes[p.name] for p in paths[:-1]}
    if dict(line.split("  ")[::-1] for line in sums.read_text("ascii").splitlines()) != expected:
        raise RuntimeError("Local checksums do not match the release files")
    for path in (paths[0], paths[2]):
        with zipfile.ZipFile(path) as archive:
            root = path.stem if path == paths[2] else "umv-" + s["version"]
            manifest = json.loads(archive.read(root + "/RELEASE-MANIFEST.json"))
        if (manifest["version"], manifest["base_commit"], manifest["working_tree_clean"]) != (s["version"], commit, True):
            raise RuntimeError("Package provenance differs from the release commit")
    if git("rev-parse", "HEAD") != commit or git("status", "--porcelain"):
        raise RuntimeError("Source changed during build")
    return paths, hashes


def deployed(version, commit, portable_hash):
    if not deploy_local.STATE.exists():
        return False
    receipt = read_json(deploy_local.STATE)
    target = deploy_local.APPS / ("umv-" + version)
    if (receipt.get("archive_sha256") != portable_hash or receipt.get("version") != version
            or Path(receipt["runtime"]) != target or not (target / "RELEASE-MANIFEST.json").is_file()):
        return False
    manifest = read_json(target / "RELEASE-MANIFEST.json")
    return (manifest["version"] == version and manifest["base_commit"] == commit and
            (target / "umv.exe").is_file() and build.sha256(target / "umv.exe") == manifest["files"]["umv.exe"]["sha256"])


def publish(s):
    if s["repo"] != build.repository():
        raise RuntimeError("origin changed during release")
    commit = prepare_commit(s)
    version = s["version"]
    tag = "v" + version
    output = build.DIST / version
    if "verified" not in s:
        print(f"{tag} · {commit[:10]} · icon {s['icon']:02d}", flush=True)
        paths, hashes = artifacts(s, commit, output)
        if s.get("deploy", True):
            if not deployed(version, commit, hashes[paths[0].name]):
                subprocess.run([sys.executable, str(ROOT / "release/deploy_local.py"), "--version", version,
                                "--existing-package", "--output", str(output)], cwd=ROOT, check=True)
            if not deployed(version, commit, hashes[paths[0].name]):
                raise RuntimeError("Local deployment verification failed")
        # Atomic, fast-forward only. A competing publication cannot move either ref.
        git("push", "--atomic", "origin", commit + ":refs/heads/main", commit + ":refs/tags/" + tag)
        git("fetch", "origin", "tag", tag)
        if git("rev-parse", tag + "^{}") != commit:
            raise RuntimeError("Unexpected release tag target")
        notes = s["message"].split(": ", 1)[-1]
        remote = build.upload(s["repo"], tag, commit, paths, True, notes,
                              prerelease=version_key(version)[-1] < len(STAGES))
        cleanup.uploaded(output, version, remote)
        s["verified"] = hashes
        cleanup.write_json(PENDING, s)
    hashes = s["verified"]
    if not s.get("deploy", True):
        # A publish-only run retains its verified downloads for later use.
        # Resume follows the saved choice rather than the CLI defaults.
        PENDING.unlink()
        print(f"Published https://github.com/{s['repo']}/releases/tag/{tag} · local installation unchanged · {output}")
        return
    if not deployed(version, commit, hashes[cleanup.filenames(version)[0]]):
        raise RuntimeError("Deployment changed before cleanup")
    # Recreate the verified receipt if interrupted during removal of the four files.
    if output.exists():
        receipt = output / (".uploaded-" + version + ".json")
        cleanup.write_json(receipt, hashes)
        cleanup.cleanup(output, version, deploy_local.STATE)
        if any((output / name).exists() for name in hashes):
            raise RuntimeError("Retained changed local artifacts; inspect before resuming")
        if not any(output.iterdir()):
            output.rmdir()
    PENDING.unlink()
    print(f"Published https://github.com/{s['repo']}/releases/tag/{tag} · {deploy_local.APPS / ('umv-' + version)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", choices=BUMPS + STAGES + ("stable",), nargs="?")
    parser.add_argument("-m", "--message", help="Conventional Commit message; also used for release notes")
    parser.add_argument("--resume", action="store_true", help="Continue the saved release")
    parser.add_argument("--version", help="Publish an explicit newer version, e.g. 0.3.7")
    parser.add_argument("--no-deploy", action="store_true", help="Publish packages without replacing the local installation")
    args = parser.parse_args()
    if args.message:
        args.message = "\n".join(args.message.splitlines()).strip()
    if args.resume and (args.kind or args.message or args.version or args.no_deploy):
        parser.error("--resume uses the saved version, message and deployment choice")
    if args.kind and args.version:
        parser.error("Choose a release type or --version, not both")
    if not args.resume and (not (args.kind or args.version) or not args.message or not args.message.strip()):
        parser.error("Choose a release type or --version with -m, or use --resume")
    if git("branch", "--show-current") != "main":
        parser.error("Run the release from main")
    build.DIST.mkdir(parents=True, exist_ok=True)
    with (build.DIST / ".publish.lock").open("a+b") as lock:
        lock.seek(0)
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        if PENDING.exists():
            state = read_json(PENDING)
            if not args.resume and ((args.kind or "explicit", args.message.strip(), not args.no_deploy) !=
                                    (state["kind"], state["message"], state.get("deploy", True)) or
                                    (args.version and args.version != state["version"])):
                parser.error("Another release is pending; use --resume")
        elif args.resume:
            parser.error("There is no pending release")
        else:
            state = begin(args.kind, args.message.strip(), explicit=args.version, deploy=not args.no_deploy)
        publish(state)


if __name__ == "__main__":
    main()
