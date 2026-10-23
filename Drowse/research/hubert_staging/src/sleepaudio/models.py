"""Sleep-specific heads on top of frozen HuBERT embeddings.

`PoolClassifier`    : one epoch -> masked mean / attention pooling over frames -> MLP -> 4 logits.
`ContextClassifier` : the same epoch encoder applied to a window of neighbouring epochs, a small bidirectional GRU
                      over the epoch vectors, and the output at the CENTRE epoch. Neighbours with no usable audio
                      (or beyond the start/end of the night) are replaced by a learned "missing" vector and are
                      flagged in the mask; the GRU never sees fabricated audio features.

Inference delay of a context model = `future` epochs x 30 s (+ the 30 s of the centre epoch itself).
"""
from __future__ import annotations

import torch
from torch import nn

from .labels import NUM_CLASSES


class EpochEncoder(nn.Module):
    """(B, T, D) frame embeddings (+ optional (B, T) frame mask) -> (B, H) epoch vector."""

    def __init__(self, d_in: int, hidden: int, pool: str, dropout: float):
        super().__init__()
        if pool not in ("mean", "attention"):
            raise ValueError(f"unknown pooling {pool!r}")
        self.pool = pool
        self.norm = nn.LayerNorm(d_in)
        self.attn = nn.Linear(d_in, 1) if pool == "attention" else None
        self.proj = nn.Sequential(nn.Linear(d_in, hidden), nn.GELU(), nn.Dropout(dropout))

    def forward(self, x: torch.Tensor, frame_mask: torch.Tensor | None = None) -> torch.Tensor:
        x = self.norm(x)
        if frame_mask is None:
            frame_mask = torch.ones(x.shape[:2], dtype=torch.bool, device=x.device)
        m = frame_mask.unsqueeze(-1)
        if self.pool == "mean":
            pooled = (x * m).sum(1) / m.sum(1).clamp(min=1)
        else:
            score = self.attn(x).masked_fill(~m, float("-inf"))
            # an all-masked row would give NaN; such rows are replaced by zeros
            w = torch.softmax(score, dim=1).nan_to_num(0.0)
            pooled = (w * x).sum(1)
        return self.proj(pooled)


class PoolClassifier(nn.Module):
    kind = "pool"

    def __init__(self, d_in: int = 768, hidden: int = 128, pool: str = "attention", dropout: float = 0.3):
        super().__init__()
        self.encoder = EpochEncoder(d_in, hidden, pool, dropout)
        self.head = nn.Linear(hidden, NUM_CLASSES)

    def forward(self, x: torch.Tensor, epoch_mask: torch.Tensor | None = None) -> torch.Tensor:
        """`x`: (B, W, T, D) with W = 1 context window of one epoch, or (B, T, D)."""
        if x.dim() == 4:
            x = x[:, x.shape[1] // 2]
        return self.head(self.encoder(x))


class ContextClassifier(nn.Module):
    kind = "context"

    def __init__(self, d_in: int = 768, hidden: int = 128, pool: str = "attention", dropout: float = 0.3,
                 past: int = 4, future: int = 4):
        super().__init__()
        self.past, self.future = past, future
        self.encoder = EpochEncoder(d_in, hidden, pool, dropout)
        self.missing = nn.Parameter(torch.zeros(hidden))
        self.gru = nn.GRU(hidden, hidden // 2, batch_first=True, bidirectional=True)
        self.drop = nn.Dropout(dropout)
        self.head = nn.Linear(hidden, NUM_CLASSES)

    def forward(self, x: torch.Tensor, epoch_mask: torch.Tensor) -> torch.Tensor:
        """`x`: (B, W, T, D) with W = past + 1 + future; `epoch_mask`: (B, W) True where the epoch has usable audio."""
        b, w, t, d = x.shape
        assert w == self.past + 1 + self.future, (w, self.past, self.future)
        h = self.encoder(x.reshape(b * w, t, d)).reshape(b, w, -1)
        h = torch.where(epoch_mask.unsqueeze(-1), h, self.missing.expand_as(h))
        out, _ = self.gru(h)
        return self.head(self.drop(out[:, self.past]))


def build_model(kind: str, d_in: int, hp: dict) -> nn.Module:
    if kind == "pool":
        return PoolClassifier(d_in, hp["hidden"], hp["pool"], hp["dropout"])
    if kind == "context":
        return ContextClassifier(d_in, hp["hidden"], hp["pool"], hp["dropout"], hp["context_past"], hp["context_future"])
    raise ValueError(f"unknown model kind {kind!r}")


class MajorityBaseline:
    """Predicts the most frequent training class for every epoch (probabilities = training class frequencies)."""

    def __init__(self, train_counts: list[int]):
        total = sum(train_counts)
        self.priors = [c / total for c in train_counts] if total else [1 / NUM_CLASSES] * NUM_CLASSES
        self.majority = int(max(range(NUM_CLASSES), key=lambda i: train_counts[i])) if total else 0
