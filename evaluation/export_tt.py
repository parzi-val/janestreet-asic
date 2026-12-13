#!/usr/bin/env python3
"""Stage one candidate as an 8×4 Tiny Tapeout local-hardening project."""

import argparse
import json
from pathlib import Path
import shutil
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
TEMPLATE_REVISION = "3b87b05b738e62103995470f655c4d218d6407fb"
TEMPLATE = f"https://raw.githubusercontent.com/TinyTapeout/ttihp-verilog-template/{TEMPLATE_REVISION}"
SRAM_TEMPLATE_REVISION = "15ac9bc8560384d1ca7b24e5df0b7b82357d98db"
SRAM_TEMPLATE = f"https://raw.githubusercontent.com/TinyTapeout/ttihp-cmos5l-sram-example/{SRAM_TEMPLATE_REVISION}"
SRAM_CELL = "RM_IHPSG13_1P_256x16_c2_bm_bist"
TITLES = {
    "pio": "Dual programmable I/O engines",
    "shifter": "Programmable timer and shifter",
    "pru": "Programmable protocol processor",
    "reactive": "Programmable link recovery and reactive protocol emulator",
    "resident-pin-rules": "Programmable pin-event rules and serial target",
}
SRAM_CONFIG = {
    "reactive": ("core.reaction.sram", "REACTIVE_IHP_SRAM"),
    "resident-pin-rules": ("core.sram", "RULES_IHP_SRAM"),
}
WRAPPER = ROOT / "shared/tt_um_js_protocol_emulator.v"


def metadata(candidate, author, clock_hz, top, filenames):
    inputs = ["HOST_DATA_0", "HOST_DATA_1", "HOST_DATA_2", "HOST_DATA_3", "HOST_REQ", "HOST_START"]
    outputs = ["HOST_REPLY_0", "HOST_REPLY_1", "HOST_REPLY_2", "HOST_REPLY_3", "HOST_ACK"]
    bidirectional = [f"PROTO_GPIO_{i}" for i in range(8)]
    values = {
        "title": TITLES[candidate], "author": author, "discord": "",
        "description": "Reloadable digital serial protocol emulator", "language": "Verilog",
        "clock_hz": clock_hz, "tiles": "8x4", "top_module": top,
    }
    lines = ["project:"]
    lines.extend(f"  {key}: {json.dumps(value)}" for key, value in values.items())
    lines.append("  source_files:")
    lines.extend(f"    - {json.dumps(name)}" for name in filenames)
    lines.append("pinout:")
    for prefix, names in (("ui", inputs), ("uo", outputs), ("uio", bidirectional)):
        lines.extend(f"  {prefix}[{i}]: {json.dumps(names[i] if i < len(names) else '')}" for i in range(8))
    lines.append("yaml_version: 6")
    return "\n".join(lines) + "\n"


def read_template(template, path):
    with urlopen(f"{template}/{path}", timeout=30) as response:
        return response.read()


def sram_settings(candidate):
    source = json.loads(read_template(SRAM_TEMPLATE, "src/config.json"))
    keys = ("meta", "MACROS", "PDN_CFG", "EXTEND_STRIPES_SRAM_ARRAY_EVERY_OTHER",
            "ERROR_ON_PDN_VIOLATIONS", "RUN_MAGIC_DRC", "ERROR_ON_ILLEGAL_OVERLAPS",
            "FP_PDN_VPITCH", "FP_PDN_VWIDTH", "FP_PDN_VSPACING", "FP_PDN_VOFFSET")
    settings = {key.removeprefix("FP_"): source[key] for key in keys}
    instance, define = SRAM_CONFIG[candidate]
    locations = settings["MACROS"][SRAM_CELL]["instances"]
    locations[instance] = locations.pop("sram")
    settings["PDN_MACRO_CONNECTIONS"] = [
        connection.replace("sram ", f"{instance} ", 1)
        for connection in source["PDN_MACRO_CONNECTIONS"]
    ]
    settings["VERILOG_DEFINES"] = [define]
    return settings


def export(candidate, destination, clock_hz, author, sram=False, byte_frames=False, edge_rx=False):
    experiments = ROOT / "experiments"
    edge_experiment = experiments / "edge-recovery-usb"
    if edge_rx and candidate != "reactive":
        raise ValueError("Edge-aligned receive requires the reactive candidate")
    candidate_dir = ROOT / candidate if candidate == "reactive" else experiments / candidate
    shifter_dir = experiments / "shifter"
    sources = sorted((candidate_dir / "rtl").glob("*.v"))
    if candidate == "reactive":
        sources.extend(sorted((shifter_dir / "rtl").glob("*.v")))
    if edge_rx:
        sources.extend([experiments / "edge-recovery/edge_sampler.v", edge_experiment / "edge_rx_port.v"])
    if not sources:
        raise ValueError(f"No RTL for {candidate}")
    config = json.loads(read_template(TEMPLATE, "src/config.json"))
    config.pop("//", None)
    config["CLOCK_PERIOD"] = 1e9 / clock_hz
    sram_files = {}
    if sram:
        config.update(sram_settings(candidate))
        for file in ("src/pdn_cfg.tcl", "src/sram_bb.v", "librelane_plugin_sram_pdn.py", "odb_stripes.py"):
            sram_files[file] = read_template(SRAM_TEMPLATE, file)
    if byte_frames:
        config.setdefault("VERILOG_DEFINES", []).append("TT_HOST_BYTE_FRAMES")
    if edge_rx:
        config.setdefault("VERILOG_DEFINES", []).append("REACTIVE_EDGE_RX")
    top = f"{WRAPPER.stem}_{candidate.replace('-', '_')}"
    destination.mkdir(parents=True, exist_ok=False)
    src = destination / "src"
    src.mkdir()
    wrapper = WRAPPER.read_text().replace(WRAPPER.stem, top, 1)
    if candidate == "reactive":
        wrapper = wrapper.replace("candidate_core core", "reactive_candidate core", 1)
    (src / f"{top}.v").write_text(wrapper)
    for source in sources:
        shutil.copy2(source, src)
    for file, contents in sram_files.items():
        (destination / file).write_bytes(contents)
    (src / "config.json").write_text(json.dumps(config, indent=2) + "\n")
    filenames = [f"{top}.v", *(source.name for source in sources)]
    if sram:
        filenames.append("sram_bb.v")
    (destination / "info.yaml").write_text(metadata(candidate, author, clock_hz, top, filenames))
    docs = destination / "docs"
    docs.mkdir()
    (docs / "info.md").write_text((candidate_dir / "README.md").read_text()
                                  + "\n" + (ROOT / "shared/host.md").read_text())
    if candidate == "resident-pin-rules":
        (destination / "tools").mkdir()
        shutil.copy2(candidate_dir / "spi_program.py", destination / "tools")
    else:
        for path in ("tools", "examples"):
            shutil.copytree(candidate_dir / path, destination / path,
                            ignore=shutil.ignore_patterns("__pycache__"))
            if candidate == "reactive":
                shutil.copytree(shifter_dir / path, destination / "shifter" / path,
                                ignore=shutil.ignore_patterns("__pycache__"))
    if candidate == "reactive":
        holdout = ROOT / "reactive/holdout"
        shutil.copy2(holdout / "rc5_rx.asm", destination / "examples/rc5_rx.asm")
        (docs / "holdout").mkdir()
        shutil.copy2(holdout / "README.md", docs / "holdout/README.md")
    if edge_rx:
        shutil.copy2(edge_experiment / "receive.asm", destination / "examples/usb_edge_receive.asm")
        shutil.copy2(experiments / "usb-ls-in-nak/nak.asm", destination / "shifter/examples/usb_nak.asm")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("candidate", choices=TITLES)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--clock-hz", type=int)
    parser.add_argument("--sram", action="store_true", help="use the IHP SRAM macro for the program store")
    parser.add_argument("--byte-frames", action="store_true", help="enable optional 8-bit host frames")
    parser.add_argument("--edge-rx", action="store_true", help="enable the reactive candidate's edge-aligned receive port")
    parser.add_argument("--author", default="Local evaluation prototype")
    args = parser.parse_args()
    default_clock = 30_000_000 if args.candidate == "pio" else 60_000_000
    clock_hz = args.clock_hz if args.clock_hz is not None else default_clock
    if clock_hz <= 0:
        parser.error("clock frequency must be positive")
    if args.sram and args.candidate not in SRAM_CONFIG:
        parser.error("--sram requires the reactive or resident-pin-rules candidate")
    if args.edge_rx and args.candidate != "reactive":
        parser.error("--edge-rx requires the reactive candidate")
    suffix = ("-sram" if args.sram else "") + ("-edge-rx" if args.edge_rx else "")
    destination = args.output or ROOT / "build" / f"tt-{args.candidate}{suffix}"
    export(args.candidate, destination, clock_hz, args.author, args.sram, args.byte_frames, args.edge_rx)
    print(destination)


if __name__ == "__main__":
    main()
