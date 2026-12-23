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
LAYOUT_COMMIT = "1477f271872f6a0fa4349aa1d1ccd99600d198f7"
RUN = "https://github.com/parzi-val/janestreet-asic/actions/runs/51355204490"
PDK = "89d42ee6d2fd9b50b86a1aada6fee6673c3e6008"
DIGESTS = {
    f"{TOP}.gds": "ac853f22f29793eb1d0a4b47f7f20a951c6c8cde571ceaf55849df82148af898",
    f"{TOP}.lef": "6c24bd31cfce6379fc723b960975da6ae4a5662d59411c68ff4aae58a5b26c33",
    f"{TOP}.v": "2050914601a3b49f47d2a6b910d3881a46395801b11309ae7003b93cd5058ef1",
}


REPORTS = {
    "metrics.json": "ef937334fafb56f2c818877336da9186050418ea73336e3986a9a29104d1ee6e",
    "openroad-irdropreport.log": "e0f62a92f7512e1825a87782650226edd3a2d79a61e7aa7a6b51cadb6a502122",
    "results.md": "9e7d59447bbdb965b8dc26916347996f52aba83101cf9e5e3ce46065c4cda20a",
    "routed-replay.log": "d99499df372e01133fc61a9931ae654d28b5c11ec44ca8033c4a4cf6692d0ef2",
}


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def check_fresh_source(fresh, submission):
    for file in [*sorted((fresh / "src").iterdir()), fresh / "info.yaml", fresh / "docs/info.md"]:
        path = file.relative_to(fresh)
        if digest(file) != digest(submission / path):
            raise ValueError(f"Fresh staged source differs from the routed release: {path}")


def check_layout(artifacts, fresh):
    flow = artifacts / "GDS_logs/runs/wokwi"
    reports = [flow / "final/metrics.json",
               flow / "59-openroad-irdropreport/openroad-irdropreport.log",
               artifacts / "precheck_reports/results.md",
               artifacts / "resident-routed-replay/routed-replay.log"]
    for report in reports:
        if digest(report) != REPORTS[report.name]:
            raise ValueError(f"Report differs from layout run {RUN} in {report.name}")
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
    replay = (artifacts / "resident-routed-replay/routed-replay.log").read_text()
    for mode in range(4):
        for dual in (0, 1):
            if f"LOOKAHEAD PASS mode={mode} dual={dual} phases=16 stream=266" not in replay:
                raise ValueError(f"Missing table test for mode {mode}, dual={dual}")
        if (f"SPI STREAM PASS mode={mode} half_ps=66664 pad_ps=5000 bytes=32" not in replay or
                f"SPI STREAM PASS mode={mode} half_ps=116662 pad_ps=5000 bytes=32" not in replay):
            raise ValueError(f"Routed replay is missing SPI mode {mode}")
    if (DIGESTS[f"{TOP}.v"] not in replay or replay.count("I2C UART PASS") != 2 or
            "fastest verified pulse stream in sweep: 20.000 Mb/s" not in replay):
        raise ValueError("Routed replay is missing the pinned netlist or part of the pin suite")


def create_package(args):
    check_layout(args.artifacts, args.fresh_stage)
    for file, period in (("board-5mhz.log", 100000), ("board-7_5mhz.log", 66664)):
        log = (args.board_replay / file).read_text()
        if (f"SPI STREAM PASS mode=0 half_ps={period} pad_ps=5000 bytes=32" not in log or
                "BOARD pair_beats=4" not in log):
            raise ValueError(f"Missing exchange result in {file}")
    crc = args.crc_replay.read_text()
    if (DIGESTS[f"{TOP}.v"] not in crc or "PIO REPLAY PASS bits=2128 pad_ps=5000" not in crc or
            "CRC PASS, 266 bytes, 4256 edges, check byte f4" not in crc):
        raise ValueError("Missing assembled controller replay against the release netlist")
    counts = json.loads(args.activity.read_text())
    if (counts["netlist_sha256"] != DIGESTS[f"{TOP}.v"] or
            counts["fifo"]["service_beats"] != 132 or counts["table"]["service_beats"] != 0):
        raise ValueError("Mismatched switching comparison")
    if args.output.exists():
        raise FileExistsError(args.output)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="resident-lookahead-") as scratch:
        package = Path(scratch) / "resident-lookahead"
        shutil.copytree(args.fresh_stage, package / "source-for-hardening")
        shutil.copytree(args.artifacts / "tt_submission", package / "github-tt-submission",
                        ignore=shutil.ignore_patterns("verified"))
        reports = package / "verification"
        reports.mkdir()
        shutil.copytree(args.artifacts / "precheck_reports", reports / "precheck",
                        ignore=shutil.ignore_patterns("verified"))
        shutil.copyfile(args.artifacts / "resident-routed-replay/routed-replay.log",
                        reports / "routed-replay.log")
        shutil.copyfile(args.crc_replay, reports / "routed-crc.log")
        shutil.copyfile(args.activity, reports / "counts.json")
        for name in ("board-5mhz.log", "board-7_5mhz.log", "spi.hex"):
            shutil.copyfile(args.board_replay / name, reports / name)
        flow = args.artifacts / "GDS_logs/runs/wokwi"
        for report in [flow / "final/metrics.json",
                       flow / "59-openroad-irdropreport/openroad-irdropreport.log",
                       flow / "58-openroad-stapostpnr/summary.rpt",
                       flow / "22-project-extendpowerstripes/project-extendpowerstripes.log",
                       *sorted((flow / "58-openroad-stapostpnr").glob("*/checks.rpt"))]:
            dest = reports / report.relative_to(flow)
            dest.parent.mkdir(exist_ok=True, parents=True)
            shutil.copyfile(report, dest)
        firmware = package / "firmware"
        firmware.mkdir()
        for name in ("resident_frames.py", "resident_host.py", "resident_demos.py",
                     "resident_peer.py", "resident_selftest.py"):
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
    for name in ("artifacts", "fresh-stage", "board-replay", "crc-replay", "activity", "output"):
        parser.add_argument("--" + name, required=True, type=Path)
    create_package(parser.parse_args())


if __name__ == "__main__":
    main()
