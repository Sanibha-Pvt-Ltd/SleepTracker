"""Hardware report (measured, not assumed) and compute/storage estimates for a manifest."""
from __future__ import annotations

import platform
import shutil
import subprocess
import time

import numpy as np
import torch

from .audio import EPOCH_SAMPLES
from .features import frames_after_pool, pick_device


def _sysctl(key: str) -> str | None:
    try:
        return subprocess.check_output(["sysctl", "-n", key], text=True).strip()
    except Exception:
        return None


def hardware_report(path: str = ".") -> dict:
    mem = _sysctl("hw.memsize")
    rep = {
        "platform": platform.platform(), "machine": platform.machine(),
        "cpu": _sysctl("machdep.cpu.brand_string") or platform.processor(), "cpu_count": torch.get_num_threads(),
        "ram_gb": round(int(mem) / 2**30, 1) if mem else None,
        "disk_free_gb": round(shutil.disk_usage(path).free / 2**30, 1),
        "torch": torch.__version__, "cuda_available": torch.cuda.is_available(),
        "mps_built": torch.backends.mps.is_built(), "mps_available": torch.backends.mps.is_available(),
        "selected_device": str(pick_device()),
    }
    if torch.cuda.is_available():
        rep["cuda_device"] = torch.cuda.get_device_name(0)
    # prove each accelerator actually runs the real encoder architecture on a 30 s input (availability flags alone
    # are not evidence). A randomly initialised HuBERT-base is enough: weights do not change what an op supports.
    from transformers import HubertConfig, HubertModel
    for name, ok in (("mps", torch.backends.mps.is_available()), ("cuda", torch.cuda.is_available())):
        if not ok:
            continue
        dev = torch.device(name)
        try:
            a = torch.randn(256, 256, device=dev)
            rep[f"{name}_matmul_ok"] = bool(torch.isfinite((a @ a).sum()).item())
            with torch.no_grad():
                HubertModel(HubertConfig()).eval().to(dev)(torch.randn(1, EPOCH_SAMPLES, device=dev))
            rep[f"{name}_hubert_base_30s_forward_ok"] = True
        except Exception as e:
            rep[f"{name}_hubert_base_30s_forward_ok"] = False
            rep[f"{name}_hubert_error"] = str(e)[:160]
    return rep


@torch.no_grad()
def benchmark_encoder(device: torch.device, batch: int = 4, repeats: int = 3, model=None) -> dict:
    """Seconds per 30 s epoch for the HuBERT-base architecture. Weights do not affect speed, so a randomly
    initialised model of the same shape is used when real weights are unavailable (`weights` says which)."""
    from transformers import HubertConfig, HubertModel
    weights = "pretrained"
    if model is None:
        model, weights = HubertModel(HubertConfig()).eval(), "random_init_same_architecture"
    model.to(device).eval()
    x = torch.randn(batch, EPOCH_SAMPLES, device=device)
    model(x)                                                    # warm-up
    if device.type == "mps":
        torch.mps.synchronize()
    t0 = time.perf_counter()
    for _ in range(repeats):
        model(x, output_hidden_states=True)
        if device.type == "mps":
            torch.mps.synchronize()
    dt = (time.perf_counter() - t0) / (repeats * batch)
    return {"device": str(device), "weights": weights, "seconds_per_30s_epoch": dt, "realtime_factor": 30 / dt}


def estimate(sessions: list[dict], cfg: dict, seconds_per_epoch: float | None) -> dict:
    """Compute and storage needed to process a manifest end to end."""
    n_epochs = sum(s["n_epochs"] for s in sessions)
    layers, pool = len(cfg["encoder"]["layers"]), cfg["encoder"]["frame_pool"]
    per_epoch_feat = layers * frames_after_pool(pool) * 768 * np.dtype(cfg["encoder"]["dtype"]).itemsize
    audio16 = EPOCH_SAMPLES * 2                                  # int16 cache

    out = {
        "sessions": len(sessions), "epochs": n_epochs, "hours": n_epochs * 30 / 3600,
        "feature_cache_gb": n_epochs * per_epoch_feat / 2**30,
        "audio16k_cache_gb": n_epochs * audio16 / 2**30,
        "per_epoch_feature_mb": per_epoch_feat / 2**20,
        # ~0.71 GB per recorded hour: size of the 1 h v3 EDF parts (all ~20 PSG channels), from the mirror's file index
        "raw_edf_gb_rough": n_epochs * 30 / 3600 * 0.71,
    }
    if seconds_per_epoch:
        out["encoder_hours_estimate"] = n_epochs * seconds_per_epoch / 3600
        out["encoder_seconds_per_epoch_measured"] = seconds_per_epoch
    return out
