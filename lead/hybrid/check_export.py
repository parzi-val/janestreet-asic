"""Compare only physical inputs with the frozen 930b5ff hybrid build."""
import hashlib
from pathlib import Path
import re
import sys


def check(project):
    lines = Path(__file__).with_name("frozen.sha256").read_text().splitlines()
    expected = {path: digest for digest, path in (line.split() for line in lines)}
    files = [p for p in (project / "src").rglob("*") if p.is_file()]
    files.extend(p for p in project.iterdir() if p.suffix in (".py", ".tcl"))
    actual = {str(p.relative_to(project)): hashlib.sha256(p.read_bytes()).hexdigest()
              for p in files}
    diff = sorted(k for k in expected.keys() | actual.keys() if expected.get(k) != actual.get(k))
    if diff:
        raise SystemExit(f"Frozen build inputs changed: {diff}")
    info = (project / "info.yaml").read_text()
    for field in ('title: "Resident + Reactive protocol emulator"', 'tiles: "8x4"',
                  'clock_hz: 60000000', 'top_module: "tt_um_js_protocol_emulator_resident_pin_rules"'):
        if f"  {field}\n" not in info:
            raise SystemExit(f"Missing metadata {field}")
    sources = re.findall(r'^    - "?([^"\n]+)"?$', info, re.M)
    if sorted(sources) != sorted(p.name for p in files if p.suffix == ".v"):
        raise SystemExit("Tiny Tapeout source list mismatch")
    page = (project / "docs/info.md").read_text()
    if page != Path(__file__).with_name("info.md").read_text():
        raise SystemExit("Missing dedicated project page")
    if re.search(r'\]\((?!https://)', page):
        raise SystemExit("Use fully qualified links in the exported project page")
    print(f"PASS {len(expected)} frozen inputs and hybrid metadata")


if __name__ == "__main__":
    check(Path(sys.argv[1]))
