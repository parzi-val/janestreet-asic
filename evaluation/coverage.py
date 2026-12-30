#!/usr/bin/env python3
"""Run the shared protocol and demo coverage fixtures and record their evidence."""

import argparse
from dataclasses import dataclass
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from fetch_sram_models import fetch
from run import CANDIDATES, ROOT


BUILD = ROOT / "build/protocol-coverage"
CASES = {
    "uart": "UART transmit and receive",
    "spi-controller": "Full-duplex SPI controller in modes 0–3",
    "i2c-controller": "I²C controller combined read, stretch and NACK",
    "spi-target": "Full-duplex SPI target streaming in modes 0–3",
    "adaptive": "Adaptive serial timing and packet-loss reports",
    "onewire": "1-Wire sensor with good and bad checksums",
    "onewire-spi": "1-Wire presence during concurrent SPI",
    "onewire-driver": "Stock Arduino OneWire driver",
    "driver-faults": "DallasTemperature CRC, silence and retry exhaustion",
    "i2c-target-spi": "Stock MCP9808 driver, target fault and concurrent SPI",
    "rc5": "RC-5 holdout and recovery from a malformed frame",
    "usb-ls": "Low-speed USB IN-to-NAK timing and rejection cases",
}


@dataclass(frozen=True)
class Suite:
    name: str
    args: tuple[str, ...]
    passes: dict[str, tuple[tuple[str, int], ...]]


def expected(*patterns):
    return tuple((pattern, 1) for pattern in patterns)


CLOCKS = (60_000_000, 30_000_000)
FAULT_PROFILES = (
    ("bad-crc", 0, 0),
    ("bad-crc", 3, 0), ("bad-crc", 3, 1), ("bad-crc", 5, 0),
    ("silent", 3, 0), ("silent", 3, 1), ("silent", 5, 0),
    ("crc-then-silent", 3, 0), ("crc-then-silent", 3, 1), ("crc-then-silent", 3, 2),
)
BASELINE = {
    "uart": expected(*(rf" PASS uart_{op} at {clock} Hz$"
                       for clock in CLOCKS for op in ("tx", "rx"))),
    "spi-controller": expected(*(rf" spi_mode{mode}\s+PASS spi at {clock} Hz$"
                                 for clock in CLOCKS for mode in range(4))),
    "i2c-controller": expected(*(rf" PASS i2c_{op} at {clock} Hz$"
                                 for clock in CLOCKS for op in ("read", "nack"))),
}


def reactive_suites(store):
    options = ("--sram",) if store == "sram" else ()
    pins = BASELINE.copy()
    for key, scenarios in (
        ("adaptive", ("adaptive", "fixed", "training", "range", "asymmetry", "restart")),
        ("onewire", ("sensor", "sensor_bad", "overflow")),
        ("onewire-spi", ("concurrent",)),
    ):
        pins[key] = expected(*(rf"^PASS {scenario} @ {clock} Hz$"
                               for clock in CLOCKS for scenario in scenarios))
    return (
        Suite("pins", (sys.executable, "experiments/reactive/tests/verify.py", *options), pins),
        Suite("onewire", ("bash", "experiments/reactive/tests/arduino.sh", *options), {
            "onewire-driver": expected(*(rf"^PASS Arduino OneWire driver @ {mhz} MHz, checksum {result}$"
                                          for mhz in (60, 30) for result in ("validated", "rejected"))),
        }),
        Suite("faults", ("bash", "experiments/third-read-fault/run.sh", *options), {
            "driver-faults": expected(
                *(rf"^PASS DallasTemperature @ {mhz} MHz, fault={profile}, read={read}, retry count={retry}$"
                  for mhz in (60, 30) for profile, read, retry in FAULT_PROFILES)
            ),
        }),
        Suite("i2c-target", (sys.executable, "experiments/i2c-sensor-target/run.py", *options), {
            "i2c-target-spi": expected(*(rf"^PASS {mhz} MHz, injected NACK #{fault},"
                                         for mhz in (60, 30) for fault in (0, 3))),
        }),
        Suite("rc5", (sys.executable, "experiments/reactive/holdout/run.py", *options), {
            "rc5": expected(*(rf"^PASS RC-5 core={clock} Hz" for clock in CLOCKS)),
        }),
        Suite("usb", ("bash", "experiments/usb-ls-in-nak/run.sh", *options), {
            "usb-ls": expected(*(rf"^PASS low-speed IN/NAK at {ppm} ppm\. 96 packets, 16 replies, 48 malformed packets rejected$"
                                 for ppm in (-500, 0, 500))),
        }),
    )


def adapters():
    profiles = {
        name: ("portable", (Suite("baseline", (sys.executable, "evaluation/run.py", name,
                                               "--sim-only"), BASELINE),))
        for name in CANDIDATES
    }
    for store in ("portable", "sram"):
        profiles[f"reactive-{store}"] = (store, reactive_suites(store))
        hybrid = (*reactive_suites(store), Suite("resident", (sys.executable, "lead/run.py",
            "--hybrid", "--lookahead", "--fifo-exchange"), {
            "spi-target": expected(*(rf"^{store} SPI STREAM PASS mode={mode} half_ps=66664 pad_ps=5000 bytes=32 .*short=1$"
                                    for mode in range(4)))
        }))
        profiles[f"hybrid-{store}"] = (store, hybrid)
    return profiles


def load_adapter(path):
    """Read an experiment's commands and expected evidence for the shared cases."""
    spec = json.loads(path.read_text())
    name = spec["name"]
    suites, seen_cases, seen_suites = [], set(), set()
    for entry in spec["suites"]:
        suite_name = entry["name"]
        command = entry["command"]
        if not re.fullmatch(r"[a-z0-9][a-z0-9-]*", suite_name) or suite_name in seen_suites:
            raise ValueError(f"invalid or duplicate suite name {suite_name!r}")
        if not isinstance(command, list) or not command or not all(isinstance(arg, str) and arg for arg in command):
            raise ValueError(f"{suite_name}: command must be a nonempty argument list")
        passes = {}
        for case, rules in entry["passes"].items():
            if case not in CASES or case in seen_cases or not rules:
                raise ValueError(f"{suite_name}: unknown, duplicate or empty case {case!r}")
            for pattern, count in rules:
                re.compile(pattern)
                if type(count) is not int or count <= 0:
                    raise ValueError(f"{case}: pass counts must be positive integers")
            passes[case] = tuple(map(tuple, rules))
            seen_cases.add(case)
        if not passes:
            raise ValueError(f"{suite_name}: declare at least one coverage case")
        suites.append(Suite(suite_name, tuple(command), passes))
        seen_suites.add(suite_name)
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]*", name) or not seen_cases:
        raise ValueError(f"invalid adapter name or empty coverage for {name!r}")
    return name, ("portable", tuple(suites))


def evaluate(profiles, selected, cases):
    results = {}
    requested = set(cases)
    for name in selected:
        store, suites = profiles[name]
        results[name] = {case: {"status": "UNPORTED"} for case in cases}
        folder = BUILD / name
        folder.mkdir(parents=True, exist_ok=True)
        env = os.environ.copy()
        if name in ("hybrid-portable", "hybrid-sram"):
            from hybrid import filelist
            env["HYBRID_FILELIST"] = filelist(folder, store == "sram")
        setup_error = None
        if store == "sram" and any(suite.passes.keys() & requested for suite in suites):
            models = ROOT / "build/sram-models"
            try:
                fetch(models)
            except (OSError, ValueError) as exc:
                setup_error = f"could not prepare the SRAM models: {exc}"
            env["REACTIVE_SRAM_MODELS"] = str(models)
        for suite in suites:
            exercised = {case: rules for case, rules in suite.passes.items() if case in cases}
            if not exercised:
                continue
            log = folder / f"{suite.name}.log"
            print(f"Running {name}/{suite.name}", file=sys.stderr, flush=True)
            error = setup_error
            with log.open("w") as output:
                if error is None:
                    try:
                        process = subprocess.run(suite.args, cwd=ROOT, env=env, stdout=output,
                                                 stderr=subprocess.STDOUT, timeout=600)
                        if process.returncode:
                            error = f"command exited with status {process.returncode}"
                    except subprocess.TimeoutExpired:
                        error = "command exceeded 600 seconds"
                    except OSError as exc:
                        error = str(exc)
                if error:
                    print(error, file=output)
            output = log.read_text(errors="replace")
            for case, rules in exercised.items():
                checks = [(len(re.findall(pattern, output, re.MULTILINE)), count)
                          for pattern, count in rules]
                mismatches = [f"found {got}, expected {want}: {pattern}"
                              for (pattern, _), (got, want) in zip(rules, checks) if got != want]
                details = ([error] if error else []) + mismatches
                results[name][case] = {"status": "FAIL" if details else "PASS",
                                       "log": str(log.relative_to(ROOT)), "details": details,
                                       "checks": sum(want for _, want in checks)}
    return results


def markdown(results, cases):
    header = ["Scenario", *results]
    rows = [header, ["---"] * len(header)]
    rows.extend([CASES[case], *(results[name][case]["status"] for name in results)] for case in cases)
    return "\n".join("| " + " | ".join(row) + " |" for row in rows) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidates", nargs="*", help="candidate profiles (default: all available)")
    parser.add_argument("--case", choices=CASES, action="append", help="select coverage rows")
    parser.add_argument("--adapter", type=Path, action="append", default=[], help="load an experiment adapter")
    args = parser.parse_args()
    profiles = adapters()
    paths = sorted((ROOT / "experiments").glob("*/coverage*.json"))
    paths.extend(sorted((ROOT / "lead").glob("coverage*.json")))
    for path in dict.fromkeys(path.resolve() for path in [*paths, *args.adapter]):
        try:
            name, adapter = load_adapter(path)
            store, existing = profiles.get(name, (adapter[0], ()))
            additions = adapter[1]
            cases_in_use = {case for suite in existing for case in suite.passes}
            suites_in_use = {suite.name for suite in existing}
            for suite in additions:
                if suite.name in suites_in_use or suite.passes.keys() & cases_in_use:
                    raise ValueError(f"{name!r} already defines suite {suite.name!r} or one of its cases")
            profiles[name] = (store, (*existing, *additions))
        except (OSError, ValueError, KeyError, TypeError, re.error) as exc:
            parser.error(f"{path}: {exc}")
    selected = list(dict.fromkeys(args.candidates or profiles))
    invalid = set(selected) - profiles.keys()
    if invalid:
        parser.error(f"unknown candidates: {', '.join(sorted(invalid))}; available: {', '.join(profiles)}")
    cases = list(dict.fromkeys(args.case or CASES))
    results = evaluate(profiles, selected, cases)
    report = markdown(results, cases)
    (BUILD / "results.md").write_text(report)
    (BUILD / "results.json").write_text(json.dumps(results, indent=2) + "\n")
    print(report, end="")
    return any(case["status"] == "FAIL" for candidate in results.values() for case in candidate.values())


if __name__ == "__main__":
    sys.exit(main())
