"""Explicit label mapping. Class ids are stored in every checkpoint; never rely on enum order elsewhere."""
from __future__ import annotations

STAGES: tuple[str, ...] = ("awake", "light", "deep", "rem")
STAGE_TO_ID = {name: i for i, name in enumerate(STAGES)}
ID_TO_STAGE = {i: name for name, i in STAGE_TO_ID.items()}
NUM_CLASSES = len(STAGES)

#: PSG-Audio .rml (Philips Sleepware G3) stage types -> Drowse stage ids.
#: Light = N1 + N2, Deep = N3, as the product spec requires.
RML_STAGE_TO_ID: dict[str, int] = {
    "Wake": STAGE_TO_ID["awake"],
    "NonREM1": STAGE_TO_ID["light"],
    "NonREM2": STAGE_TO_ID["light"],
    "NonREM3": STAGE_TO_ID["deep"],
    "REM": STAGE_TO_ID["rem"],
}

#: Stage types present in the files that are deliberately not a training label.
RML_UNSCORED_TYPES = frozenset({"NotScored", "QuietSleep"})

UNLABELED = -1


def label_map_json() -> dict[str, int]:
    """The mapping as stored in checkpoints and reports."""
    return dict(STAGE_TO_ID)
