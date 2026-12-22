#!/usr/bin/env python3
"""Package and verify the pinned Resident layout, reports, and board demos."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
from tempfile import TemporaryDirectory

BOARD = Path(__file__).resolve().parent
TOP = "tt_um_js_protocol_emulator_resident_pin_rules"
LAYOUT_COMMIT = "1d7e10a9fbd9b8b3da7512f5ad72c8006099b565"
RUN = "https://github.com/parzi-val/janestreet-asic/actions/runs/51137726708"
PDK = "89d42ee6d2fd9b50b86a1aada6fee6673c3e6008"
DIGESTS = {
    f"{TOP}.gds": "5ca52b848c57e27e6c40f78479b384b751d007def1be422e5c8c1206421b388f",
    f"{TOP}.lef": "9004e1c0a40e8294a3bc597f448f5368dd62c6337a1534d54d385acc63420635",
    f"{TOP}.v": "981b3d0be008433f63dd77d0280f3e03a2916ea4595351bb3355a6b962505f3e",
}


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def check_fresh_source(fresh, submission):
    for file in [*sorted((fresh / "src").iterdir()), fresh / "info.yaml", fresh / "docs/info.md"]:
        path = file.relative_to(fresh)
        if digest(file) != digest(submission / path):
            raise ValueError(f"Fresh staged source differs from the routed release: {path}")


def check_layout(artifacts, fresh, fresh_replay):
    submission = artifacts / "tt_submission"
    outputs = submission / "tt_submission"
    provenance = json.loads((outputs / "commit_id.json").read_text())
    pdk = json.loads((outputs / "pdk.json").read_text())
    if (provenance["commit"], provenance["workflow_url"], pdk["PDK_VERSION"]) != (LAYOUT_COMMIT, RUN, PDK):
        raise ValueError("Unexpected layout provenance")
    for name, expected in DIGESTS.items():
        if digest(outputs / name) != expected:
            raise ValueError(f"Pinned digest failed for {name}")
    precheck = (artifacts / "precheck_reports/results.md").read_text()
    checks = [line for line in precheck.splitlines() if line.startswith("| ")][1:]
    if len(checks) != 10 or any(not line.endswith("| ✅ |") for line in checks):
        raise ValueError("The Tiny Tapeout reports must show all ten prechecks passing")
    check_fresh_source(fresh, submission)
    replay = fresh_replay.read_text()
    for mode in range(4):
        if (f"SPI STREAM PASS mode={mode} half_ps=66664 pad_ps=5000 bytes=32" not in replay or
                f"SPI STREAM PASS mode={mode} half_ps=116662 pad_ps=5000 bytes=32" not in replay):
            raise ValueError(f"Fresh routed replay is missing SPI mode {mode}")
    if (DIGESTS[f"{TOP}.v"] not in replay or replay.count("I2C UART PASS") != 2 or
            "fastest verified pulse stream in sweep: 20.000 Mb/s" not in replay):
        raise ValueError("Fresh routed replay is missing the pinned netlist or part of the pin suite")


def create_package(args):
    check_layout(args.artifacts, args.fresh_stage, args.fresh_replay)
    if "SPI STREAM PASS" not in (args.board_replay / "board-5mhz.log").read_text():
        raise ValueError("Missing the passing 5 MHz board-host model result")
    if args.output.exists():
        raise FileExistsError(args.output)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="resident-byte-frames-") as scratch:
        package = Path(scratch) / "resident-byte-frames"
        shutil.copytree(args.fresh_stage, package / "source-for-hardening")
        shutil.copytree(args.artifacts / "tt_submission", package / "github-tt-submission")
        reports = package / "verification"
        reports.mkdir()
        shutil.copytree(args.artifacts / "precheck_reports", reports / "precheck")
        shutil.copyfile(args.fresh_replay, reports / "fresh-routed-replay.log")
        for name in ("board-5mhz.log", "board-7_5mhz.log", "spi.hex"):
            shutil.copyfile(args.board_replay / name, reports / name)
        for name in ("metrics.json", "openroad-irdropreport.log"):
            shutil.copyfile(args.signoff / name, reports / name)
        firmware = package / "firmware"
        firmware.mkdir()
        for name in ("resident_frames.py", "resident_host.py", "resident_demos.py", "resident_peer.py"):
            shutil.copyfile(BOARD / name, firmware / name)
        subprocess.run([sys.executable, str(BOARD / "generate_demos.py"),
                        str(firmware / "resident_data.py")], check=True)
        shutil.copyfile(BOARD / "README.md", package / "README.md")
        (package / "provenance.json").write_text(json.dumps({
            "layout_commit": LAYOUT_COMMIT,
            "layout_workflow": RUN,
            "pdk_revision": PDK,
            "board_software_commit": subprocess.check_output(
                ["git", "rev-parse", "HEAD"], cwd=BOARD, text=True).strip(),
            "board_bench_status": "routed simulation; physical board measurement pending",
        }, indent=2) + "\n")
        files = sorted(path for path in package.rglob("*") if path.is_file())
        manifest = {str(path.relative_to(package)): digest(path) for path in files}
        (package / "SHA256SUMS").write_text("".join(
            f"{checksum}  {name}\n" for name, checksum in manifest.items()
        ))
        with tarfile.open(args.output, "x:gz") as archive:
            archive.add(package, arcname=package.name)
        with tarfile.open(args.output, "r:gz") as archive:
            names = {str(Path(member.name).relative_to(package.name)) for member in archive if member.isfile()}
            if names != manifest.keys() | {"SHA256SUMS"}:
                raise ValueError("Archive entries differ from the manifest")
            for name, expected in manifest.items():
                with archive.extractfile(f"{package.name}/{name}") as entry:
                    if sha256(entry.read()).hexdigest() != expected:
                        raise ValueError(f"Archive verification failed for {name}")
    print(f"{args.output} verified ({len(manifest)} files)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("artifacts", "fresh-stage", "fresh-replay", "board-replay", "signoff", "output"):
        parser.add_argument("--" + name, required=True, type=Path)
    create_package(parser.parse_args())


if __name__ == "__main__":
    main()
