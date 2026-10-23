"""Download helper for the PSG-Audio v3 files from the third-party Hugging Face mirror.

The official copy is on ScienceDB (doi 10.11922/sciencedb.00345, behind time-limited FTP credentials). The mirror is
UNOFFICIAL: its provenance cannot be verified against the official host (its README mentions a SHA256SUMS file that
is not present at the pinned revision). Anything derived from it must be reported as such.
"""
from __future__ import annotations

import json
import random
import re
import socket
from pathlib import Path

REPO = "Samuelsantos777/psg-audio-v3-unofficial-mirror"


def _reachable(host: str, port: int = 443, timeout: float = 8.0) -> bool:
    try:
        socket.create_connection((host, port), timeout=timeout).close()
        return True
    except OSError:
        return False


def fetch_mirror(raw_root: Path, sessions: list[str] | None, pilot: int, seed: int, audio: bool, revision: str) -> None:
    from huggingface_hub import HfApi, hf_hub_download
    info = HfApi().dataset_info(REPO, revision=revision, files_metadata=True)
    files = {s.rfilename: s.size for s in info.siblings}
    ids = sorted(re.search(r"APNEA_RML/(.+)\.rml$", f).group(1) for f in files if f.startswith("APNEA_RML/"))  # type: ignore[union-attr]
    if sessions:
        pick = sessions
    elif pilot:
        pick = sorted(random.Random(seed).sample(ids, pilot))     # chosen from ids only, never from labels
    else:
        pick = ids
    raw_root.mkdir(parents=True, exist_ok=True)
    for sid in pick:
        hf_hub_download(REPO, f"APNEA_RML/{sid}.rml", repo_type="dataset", revision=revision, local_dir=str(raw_root))
    print(f"annotations downloaded for {len(pick)} sessions")
    if not audio:
        return
    edfs = [f for sid in pick for f in sorted(files) if f.startswith(f"APNEA_EDF/{sid}/")]
    total = sum(files[f] for f in edfs) / 1e9
    print(f"audio: {len(edfs)} EDF files, {total:.1f} GB. Large files are served from Hugging Face's storage hosts.")
    if not _reachable("cas-server.xethub.hf.co"):
        raise SystemExit("cannot reach cas-server.xethub.hf.co:443 (Hugging Face large-file storage) from this network; "
                         "the EDF audio cannot be downloaded here. Provide the files another way and point "
                         "--raw-root at a directory with APNEA_EDF/ and APNEA_RML/.")
    for f in edfs:
        hf_hub_download(REPO, f, repo_type="dataset", revision=revision, local_dir=str(raw_root))
    (raw_root / "FETCHED_FROM_UNOFFICIAL_MIRROR.json").write_text(json.dumps({"repo": REPO, "revision": revision, "sessions": pick}))
