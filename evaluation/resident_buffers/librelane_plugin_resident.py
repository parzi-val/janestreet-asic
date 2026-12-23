"""Place one balanced clock stage and local SRAM buffers before routing."""

from pathlib import Path
from librelane.steps import Step
from librelane.steps.openroad import DetailedPlacement


@Step.factory.register()
class ResidentBuffers(DetailedPlacement):
    id = "Project.ResidentBuffers"
    name = "Buffer Resident clock branches and SRAM pins"

    def get_script_path(self):
        return str(Path(__file__).with_name("resident_buffers.tcl"))
