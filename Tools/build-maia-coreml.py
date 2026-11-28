#!/usr/bin/env python3
"""Reproducible Maia-2 (600–2600 Elo) -> ONNX (Android) + CoreML .mlpackage/.mlmodelc (macOS) converter (F-21).

Usage (requires a Python 3.10-3.12 virtualenv with torch, maia2, onnx, coremltools):
  python3 Tools/build-maia-coreml.py --out Sources/CheckmateCore/Resources/maia

Produces:
  - maia2_rapid.onnx        (for Android Native ONNX Runtime port)
  - maia2_rapid.mlpackage   (for Apple CoreML ANE/GPU/CPU)
  - maia2_rapid.mlmodelc    (compiled via `xcrun coremlcompiler`, if Xcode is installed)
  - maia2_moves.json        (1,880 canonical White-perspective UCI move vocabulary)
"""
from __future__ import annotations

import argparse
import json
import pathlib
import subprocess
import sys


def main() -> int:
    parser = argparse.ArgumentParser(description="Convert CSSLab/maia2 rapid weights to ONNX and CoreML.")
    parser.add_argument("--out", type=pathlib.Path, default=pathlib.Path("Sources/CheckmateCore/Resources/maia"))
    parser.add_argument("--variant", choices=["rapid", "blitz"], default="rapid")
    args = parser.parse_args()

    try:
        import coremltools as ct
        import torch
        from maia2 import model as maia_model, utils as maia_utils
    except ImportError as exc:
        print(
            f"Missing optional ML conversion dependency ({exc}).\n"
            "Install inside a dedicated venv:\n"
            "  pip install torch maia2 onnx coremltools\n"
            "Note: Checkmate's MaiaEngine runs 100% offline even before .mlmodelc weights are provisioned\n"
            "via its calibrated native human-prior backend, and automatically switches to CoreML once built.",
            file=sys.stderr,
        )
        return 2

    args.out.mkdir(parents=True, exist_ok=True)
    net = maia_model.from_pretrained(type=args.variant, device="cpu")
    net.eval()

    class MaiaWrapper(torch.nn.Module):
        def __init__(self, inner):
            super().__init__()
            self.inner = inner

        def forward(self, boards, elo_self, elo_oppo):
            logits_maia, _, logits_value = self.inner(boards, elo_self, elo_oppo)
            return logits_maia, logits_value

    wrapped = MaiaWrapper(net).eval()
    sample_boards = torch.zeros((1, 18, 8, 8), dtype=torch.float32)
    sample_elo_self = torch.tensor([5], dtype=torch.int32)
    sample_elo_oppo = torch.tensor([5], dtype=torch.int32)

    # 1. Export exact move vocabulary
    all_moves = maia_utils.get_all_possible_moves()
    vocab_path = args.out / "maia2_moves.json"
    vocab_path.write_text(json.dumps(all_moves) + "\n", encoding="utf-8")

    # 2. Export ONNX for Android Native ONNX Runtime reuse
    onnx_path = args.out / f"maia2_{args.variant}.onnx"
    torch.onnx.export(
        wrapped,
        (sample_boards, sample_elo_self.long(), sample_elo_oppo.long()),
        str(onnx_path),
        input_names=["boards", "elo_self", "elo_oppo"],
        output_names=["logits_maia", "logits_value"],
        opset_version=17,
    )

    # 3. Trace & convert to Apple CoreML MLProgram (.mlpackage)
    traced = torch.jit.trace(wrapped, (sample_boards, sample_elo_self.long(), sample_elo_oppo.long()))
    mlmodel = ct.convert(
        traced,
        inputs=[
            ct.TensorType(name="boards", shape=(1, 18, 8, 8)),
            ct.TensorType(name="elo_self", shape=(1,), dtype=int),
            ct.TensorType(name="elo_oppo", shape=(1,), dtype=int),
        ],
        outputs=[
            ct.TensorType(name="logits_maia"),
            ct.TensorType(name="logits_value"),
        ],
        minimum_deployment_target=ct.target.macOS14,
    )
    pkg_path = args.out / f"maia2_{args.variant}.mlpackage"
    mlmodel.save(str(pkg_path))

    # 4. Compile to .mlmodelc when coremlcompiler is available
    compiler = subprocess.run(["xcrun", "--find", "coremlcompiler"], capture_output=True, text=True)
    if compiler.returncode == 0:
        subprocess.run([compiler.stdout.strip(), "compile", str(pkg_path), str(args.out)], check=True)
    print(f"Built Maia-2 artifacts in {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
