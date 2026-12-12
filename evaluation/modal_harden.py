#!/usr/bin/env python3
"""Run the staged shifter in an ephemeral, CPU-only Modal sandbox."""

import argparse
import importlib.util
from pathlib import Path
import shutil
import sys
import tempfile

import modal

ROOT = Path(__file__).resolve().parents[1]
IMAGE = (
    "ghcr.io/librelane/librelane:3.1.0rc1@"
    "sha256:d90af780ed57005a767946aeb1f354a19c93097cfa09f31c09140146cf096701"
)


def stage_design(project, stage, script):
    staging_src = stage / "src"
    staging_src.mkdir()
    shutil.copy2(project / "info.yaml", stage)
    shutil.copy2(script, stage / "run.zsh")
    for path in (project / "src").iterdir():
        if path.suffix == ".v" or path.name == "config_merged.json":
            shutil.copy2(path, staging_src)
    if not (staging_src / "config_merged.json").is_file():
        raise ValueError("Generate the Tiny Tapeout merged configuration before running")


def harden(project, output, timeout):
    librelane = importlib.util.find_spec("librelane")
    if librelane is None or librelane.origin is None:
        raise RuntimeError("Install the action's LibreLane Python package before running")
    output.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix="tt-modal-input-") as temporary:
        stage = Path(temporary)
        stage_design(project, stage, ROOT / "evaluation/physical_modal.zsh")
        image = (modal.Image.from_registry(IMAGE)
                 .add_local_dir(stage, remote_path="/input")
                 .add_local_dir(Path(librelane.origin).parent,
                                remote_path="/host_librelane/librelane", ignore=["**/__pycache__/**"]))
        app = modal.App("tt-shifter-physical-verification")
        with modal.enable_output(), app.run():
            sandbox = modal.Sandbox.create("zsh", "-fc", "sleep infinity", app=app, image=image,
                                           cpu=4, memory=8192, timeout=timeout)
            print(f"Modal sandbox {sandbox.object_id}", flush=True)
            try:
                process = sandbox.exec("zsh", "-f", "/input/run.zsh", timeout=timeout - 60)
                with (output / "flow.log").open("w", buffering=1) as log:
                    for line in process.stdout:
                        log.write(line)
                        if any(prefix in line for prefix in (
                            "PHYSICAL:", "[ERROR", "[WARNING", "==== ", "violations", "Traceback",
                        )):
                            print(line.rstrip(), flush=True)
                    errors = process.stderr.read()
                    log.write(errors)
                    if errors:
                        print(errors, file=sys.stderr, end="")
                status = process.wait()
                (output / "artifacts.tar.gz").write_bytes(
                    sandbox.filesystem.read_bytes("/tmp/shifter-artifacts.tar.gz")
                )
                return status
            finally:
                sandbox.terminate()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, default=ROOT / "build/tt-shifter")
    parser.add_argument("--output", type=Path, default=ROOT / "build/official-shifter")
    parser.add_argument("--timeout", type=int, default=5400)
    args = parser.parse_args()
    if args.timeout <= 120:
        parser.error("time limit must exceed two minutes")
    return harden(args.project, args.output, args.timeout)


if __name__ == "__main__":
    sys.exit(main())
