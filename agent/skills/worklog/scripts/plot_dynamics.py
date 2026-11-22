#!/usr/bin/env python3
"""Plot Training dynamics figures aligned with ali:6006 TensorBoard pinned metrics.

Usage:
    plot_dynamics.py <out-dir> [<label>=]<tb-run-dir> [[<label>=]<tb-run-dir> ...]
        [--preset auto|rl|mopd]
        [--layout grouped|grid]
        [--groups g1,g2,...]
        [--extra group=tag1,tag2]
        [--smooth 0.0]
        [--x-min N] [--x-max N]
        [--tb-root /mnt/cpfs/cache/xuyucheng/runs/tensorboard]
        [--summary] [--tb-url]

Presets mirror the exact 11 RL_TAGS and 12 MOPD_TAGS auto-pinned on ali:6006:
  rl:   reward (4), train (2), critic (1, independent critic step axis), offpolicy (4)
  mopd: train (4), rollout (3), offpolicy (3), system (2)
"""

from __future__ import annotations

import argparse
import collections
import glob
import json
import math
import os
import re
import statistics
import sys
import urllib.parse

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.lines import Line2D
from tensorboard.backend.event_processing import event_accumulator

TB_BASE = "https://dsw-gateway-cn-wulanchabu.data.aliyun.com/dsw-1007063/proxy/6006/"
DEFAULT_TB_ROOT = "/mnt/cpfs/cache/xuyucheng/runs/tensorboard"

# Exact 11 RL and 12 MOPD tags auto-pinned on ali:6006 TensorBoard.
# Each group is (strip_prefix, x_label, [tags...]).
PRESET_GROUPS: dict[str, dict[str, tuple[str, str, list[str]]]] = {
    "rl": {
        "reward": (
            "harbor_selected/overall/",
            "step",
            [
                "harbor_selected/overall/native_accuracy",
                "harbor_selected/overall/penalty_turns/sample_rate",
                "harbor_selected/overall/total_generated_tokens_per_sample/mean",
                "harbor_selected/overall/total_turns_per_sample/mean",
            ],
        ),
        "train": (
            "",
            "step",
            [
                "Actor-inner/grad_norm",
                "iteration_time",
            ],
        ),
        "critic": (
            "Critic-inner/",
            "critic step",
            [
                "Critic-inner/loss",
            ],
        ),
        "offpolicy": (
            "",
            "step",
            [
                "policy_rollout_version_gap/mean",
                "sampling_logprob_diff",
                "tis_clip_fraction/all_tis_clip_fraction_sample",
                "tis_clip_fraction/all_tis_clip_fraction_token",
            ],
        ),
    },
    "mopd": {
        "train": (
            "train/",
            "step",
            [
                "train/full_vocab_loss",
                "train/top1_agree",
                "train/actor_grad_norm",
                "train/entropy/actor",
            ],
        ),
        "rollout": (
            "rollout/",
            "step",
            [
                "rollout/tokens/mean",
                "rollout/truncated_rate",
                "rollout/policy_rollout_version_gap/mean",
            ],
        ),
        "offpolicy": (
            "offpolicy/",
            "step",
            [
                "offpolicy/full_vocab_turn_logratio_mean",
                "offpolicy/sampling_logprob_diff",
                "offpolicy/tis_keep/all",
            ],
        ),
        "system": (
            "system/fullyasync/",
            "step",
            [
                "system/fullyasync/pre_train_q",
                "system/fullyasync/reject_rate",
            ],
        ),
    },
}

_MOPD_NAME_RE = re.compile(
    r"(?:^|[_/-])(fv[-_]?mopd|fv[-_]?opsd|topk[-_]?opsd|hinted[-_]?opsd|hinted[-_]?rollout|mopd|opsd)(?:$|[_/-])",
    re.IGNORECASE,
)
_RL_NAME_RE = re.compile(
    r"(?:^|[_/-])(mix[-_]?ppo|ptc[-_]?ppo|dtc[-_]?ppo|ptc[-_]?grpo|ppo|grpo)(?:$|[_/-])",
    re.IGNORECASE,
)

COLORS = [
    "tab:orange",
    "tab:blue",
    "tab:red",
    "tab:green",
    "tab:purple",
    "tab:brown",
    "tab:pink",
    "tab:gray",
    "tab:olive",
    "tab:cyan",
]

SHORT_TITLES = {
    "harbor_selected/overall/native_accuracy": "native_accuracy",
    "harbor_selected/overall/penalty_turns/sample_rate": "penalty_turns/sample_rate",
    "harbor_selected/overall/total_generated_tokens_per_sample/mean": "generated_tokens/mean",
    "harbor_selected/overall/total_turns_per_sample/mean": "turns/mean",
    "tis_clip_fraction/all_tis_clip_fraction_sample": "tis_clip_fraction/sample",
    "tis_clip_fraction/all_tis_clip_fraction_token": "tis_clip_fraction/token",
    "policy_rollout_version_gap/mean": "version_gap/mean",
    "rollout/policy_rollout_version_gap/mean": "version_gap/mean",
    "offpolicy/full_vocab_turn_logratio_mean": "turn_logratio_mean",
}


def classify_preset(names: list[str], logged: set[str]) -> str:
    for name in names:
        if _RL_NAME_RE.search(name):
            return "rl"
    for name in names:
        if _MOPD_NAME_RE.search(name):
            return "mopd"
    rl_tags = {t for _, _, ts in PRESET_GROUPS["rl"].values() for t in ts}
    mopd_tags = {t for _, _, ts in PRESET_GROUPS["mopd"].values() for t in ts}
    return "rl" if len(logged & rl_tags) >= len(logged & mopd_tags) else "mopd"


def resolve_run_path(raw: str, tb_root: str) -> str:
    if os.path.exists(raw):
        return os.path.abspath(raw)
    candidate = os.path.join(tb_root, raw)
    if os.path.exists(candidate):
        return os.path.abspath(candidate)
    raise SystemExit(f"error: TensorBoard path not found: {raw} (also checked {candidate})")


def parse_run_spec(spec: str, tb_root: str) -> tuple[str, str]:
    if "=" in spec:
        label, raw_path = spec.split("=", 1)
    else:
        raw_path = spec
        label = os.path.basename(os.path.normpath(raw_path))
    return label.strip(), resolve_run_path(raw_path.strip(), tb_root)


def load_scalars(path: str) -> dict[str, dict[int, float]]:
    if os.path.isdir(path):
        files = sorted(glob.glob(os.path.join(path, "events.out.tfevents.*")))
    elif os.path.isfile(path):
        files = [path]
    else:
        files = []
    if not files:
        raise SystemExit(f"error: no events.out.tfevents.* under {path}")
    scalars: dict[str, dict[int, float]] = collections.defaultdict(dict)
    for ev in files:
        acc = event_accumulator.EventAccumulator(
            ev, size_guidance={event_accumulator.SCALARS: 0}
        )
        acc.Reload()
        for tag in acc.Tags().get("scalars", []):
            scalars[tag].update((e.step, e.value) for e in acc.Scalars(tag))
    return scalars


def expand_tags(tags: list[str], logged: set[str]) -> list[str]:
    out: list[str] = []
    for tag in tags:
        if tag.endswith("/*"):
            prefix = tag[:-1]
            out.extend(sorted(t for t in logged if t.startswith(prefix)))
        else:
            out.append(tag)
    return out


def ema(values: list[float], weight: float) -> list[float]:
    if weight <= 0.0 or len(values) <= 1:
        return values
    out: list[float] = []
    acc = values[0]
    for v in values:
        acc = acc * weight + (1.0 - weight) * v
        out.append(acc)
    return out


def panel_title(tag: str, prefix: str) -> str:
    if tag in SHORT_TITLES:
        return SHORT_TITLES[tag]
    if prefix and tag.startswith(prefix):
        return tag[len(prefix) :]
    return tag


def filter_points(
    series: dict[int, float], x_min: int | None, x_max: int | None
) -> tuple[list[int], list[float]]:
    pts = sorted(
        (s, v)
        for s, v in series.items()
        if (x_min is None or s >= x_min)
        and (x_max is None or s <= x_max)
        and math.isfinite(v)
    )
    return [s for s, _ in pts], [v for _, v in pts]


def plot_panel(
    ax,
    tag: str,
    title: str,
    xlabel: str,
    runs: list[tuple[str, dict[str, dict[int, float]]]],
    smooth: float,
    x_min: int | None,
    x_max: int | None,
) -> bool:
    plotted = False
    for idx, (label, scalars) in enumerate(runs):
        if tag not in scalars:
            continue
        xs, ys = filter_points(scalars[tag], x_min, x_max)
        if not xs:
            continue
        color = COLORS[idx % len(COLORS)]
        marker = "o" if len(xs) == 1 else None
        if smooth > 0.0 and len(xs) > 1:
            ax.plot(xs, ys, color=color, linewidth=0.9, alpha=0.28)
            ax.plot(xs, ema(ys, smooth), color=color, linewidth=1.7, label=label)
        else:
            ax.plot(
                xs,
                ys,
                color=color,
                linewidth=1.5,
                marker=marker,
                markersize=3.5 if marker else None,
                label=label,
            )
        plotted = True
    ax.set_title(title, fontsize=10, pad=6)
    ax.set_xlabel(xlabel, fontsize=8.5)
    ax.grid(True, linestyle="--", linewidth=0.5, alpha=0.45)
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.tick_params(labelsize=8.5)
    return plotted


def render_figure(
    out_path: str,
    panels: list[tuple[str, str, str]],
    runs: list[tuple[str, dict[str, dict[int, float]]]],
    smooth: float,
    x_min: int | None,
    x_max: int | None,
    ncols: int | None = None,
) -> str | None:
    if not panels:
        return None
    if ncols is None:
        ncols = len(panels) if len(panels) <= 3 else math.ceil(len(panels) / 2)
    nrows = math.ceil(len(panels) / ncols)
    fig, axes = plt.subplots(
        nrows,
        ncols,
        figsize=(4.3 * ncols, 3.1 * nrows + 0.65),
        dpi=140,
        squeeze=False,
        facecolor="white",
    )
    flat = [ax for row in axes for ax in row]
    any_data = False
    for ax, (tag, title, xlabel) in zip(flat, panels):
        if plot_panel(ax, tag, title, xlabel, runs, smooth, x_min, x_max):
            any_data = True
        else:
            ax.text(
                0.5,
                0.5,
                "no data",
                ha="center",
                va="center",
                fontsize=9,
                color="gray",
                transform=ax.transAxes,
            )
    for ax in flat[len(panels) :]:
        ax.set_visible(False)
    if not any_data:
        plt.close(fig)
        return None

    handles = [
        Line2D([0], [0], color=COLORS[i % len(COLORS)], linewidth=2.0, label=label)
        for i, (label, _) in enumerate(runs)
    ]
    fig.legend(
        handles=handles,
        loc="upper center",
        bbox_to_anchor=(0.5, 0.995),
        ncol=min(len(runs), 3),
        frameon=False,
        fontsize=9,
    )
    fig.tight_layout(rect=(0.0, 0.0, 1.0, 0.93 if nrows == 1 else 0.955))
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    fig.savefig(out_path, dpi=140)
    plt.close(fig)
    return out_path


def build_tb_url(run_paths: list[str], tags: list[str], tb_root: str) -> str:
    rel_runs: list[str] = []
    tb_root_abs = os.path.abspath(tb_root)
    for p in run_paths:
        if os.path.isfile(p):
            p = os.path.dirname(p)
        if p.startswith(tb_root_abs + os.sep):
            rel = os.path.relpath(p, tb_root_abs)
        else:
            rel = os.path.basename(os.path.normpath(p))
        rel_runs.append(re.escape(rel))
    params: dict[str, str] = {"runFilter": "|".join(rel_runs)}
    if tags:
        cards = [{"plugin": "scalars", "tag": t} for t in tags]
        params["pinnedCards"] = json.dumps(cards, separators=(",", ":"))
    return TB_BASE + "#timeseries&" + urllib.parse.urlencode(params, safe="|")


def print_summary(
    runs: list[tuple[str, dict[str, dict[int, float]]]],
    ordered_tags: list[str],
    x_min: int | None,
    x_max: int | None,
) -> None:
    print("\n=== Scalar Summary ===")
    for label, scalars in runs:
        print(f"\n[{label}]")
        missing = [t for t in ordered_tags if t not in scalars]
        print(f"{'tag':<62} {'steps':<11} {'first':>9} {'min':>9} {'max':>9} {'mean':>9} {'last5':>9} {'last':>9}")
        for tag in ordered_tags:
            if tag not in scalars:
                continue
            xs, ys = filter_points(scalars[tag], x_min, x_max)
            if not xs:
                continue
            last5 = statistics.fmean(ys[-5:])
            print(
                f"{tag:<62} {f'{xs[0]}..{xs[-1]}':<11} "
                f"{ys[0]:>9.4g} {min(ys):>9.4g} {max(ys):>9.4g} "
                f"{statistics.fmean(ys):>9.4g} {last5:>9.4g} {ys[-1]:>9.4g}"
            )
        if missing:
            print(f"missing pinned tags ({len(missing)}): {', '.join(missing)}")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Plot Training dynamics aligned with ali:6006 TensorBoard pinned metrics."
    )
    parser.add_argument("out_dir", help="Output directory for PNG figures")
    parser.add_argument(
        "runs",
        nargs="+",
        help="[label=]<tb-run-dir> (relative paths resolve under --tb-root)",
    )
    parser.add_argument(
        "--preset",
        choices=("auto", "rl", "mopd"),
        default="auto",
        help="Metric preset aligned with ali:6006 TensorBoard pins (default: auto)",
    )
    parser.add_argument(
        "--layout",
        choices=("grouped", "grid"),
        default="grouped",
        help="grouped: one PNG per semantic group; grid: single combined dynamics.png",
    )
    parser.add_argument(
        "--groups",
        default="",
        help="Comma-separated subset of groups to plot (e.g. reward,actor,critic)",
    )
    parser.add_argument(
        "--extra",
        action="append",
        default=[],
        help="Append tags as group=tag1,tag2 (repeatable; supports prefix/*)",
    )
    parser.add_argument(
        "--smooth",
        type=float,
        default=0.0,
        help="Optional TensorBoard-style EMA weight in [0, 1) (default: 0.0)",
    )
    parser.add_argument("--x-min", type=int, default=None, help="Minimum step filter")
    parser.add_argument("--x-max", type=int, default=None, help="Maximum step filter")
    parser.add_argument(
        "--tb-root",
        default=DEFAULT_TB_ROOT,
        help=f"Base directory for relative run paths (default: {DEFAULT_TB_ROOT})",
    )
    parser.add_argument(
        "--summary",
        action="store_true",
        help="Print per-run scalar statistics and missing pinned tags",
    )
    parser.add_argument(
        "--tb-url",
        action="store_true",
        help="Print TensorBoard URL with plotted tags pinned",
    )
    args = parser.parse_args()

    if not (0.0 <= args.smooth < 1.0):
        raise SystemExit("error: --smooth must be in [0.0, 1.0)")

    parsed = [parse_run_spec(spec, args.tb_root) for spec in args.runs]
    runs = [(label, load_scalars(path)) for label, path in parsed]
    logged = {tag for _, scalars in runs for tag in scalars}

    preset = (
        classify_preset([p for _, p in parsed] + [l for l, _ in parsed], logged)
        if args.preset == "auto"
        else args.preset
    )
    groups: dict[str, tuple[str, str, list[str]]] = {
        k: (pref, xlab, list(tags)) for k, (pref, xlab, tags) in PRESET_GROUPS[preset].items()
    }

    for item in args.extra:
        if "=" not in item:
            raise SystemExit(f"error: --extra expects group=tag1,tag2, got: {item}")
        gname, raw_tags = item.split("=", 1)
        extra_tags = [t.strip() for t in raw_tags.split(",") if t.strip()]
        if gname in groups:
            pref, xlab, existing = groups[gname]
            groups[gname] = (pref, xlab, existing + extra_tags)
        else:
            groups[gname] = ("", "step", extra_tags)

    if args.groups:
        wanted = [g.strip() for g in args.groups.split(",") if g.strip()]
        unknown = [g for g in wanted if g not in groups]
        if unknown:
            raise SystemExit(
                f"error: unknown group(s) {unknown}; available: {list(groups)}"
            )
        groups = {g: groups[g] for g in wanted}

    all_expected_tags: list[str] = []
    all_plotted_tags: list[str] = []
    written: list[str] = []

    if args.layout == "grid":
        panels: list[tuple[str, str, str]] = []
        for _, (prefix, xlabel, raw_tags) in groups.items():
            expanded = expand_tags(raw_tags, logged)
            all_expected_tags.extend(expanded)
            for t in expanded:
                if t in logged:
                    panels.append((t, panel_title(t, prefix), xlabel))
                    all_plotted_tags.append(t)
        out_path = os.path.join(args.out_dir, "dynamics.png")
        saved = render_figure(
            out_path,
            panels,
            runs,
            args.smooth,
            args.x_min,
            args.x_max,
            ncols=min(4, max(1, len(panels))),
        )
        if saved:
            written.append(saved)
    else:
        for gname, (prefix, xlabel, raw_tags) in groups.items():
            expanded = expand_tags(raw_tags, logged)
            all_expected_tags.extend(expanded)
            panels = [
                (t, panel_title(t, prefix), xlabel) for t in expanded if t in logged
            ]
            all_plotted_tags.extend(t for t, _, _ in panels)
            out_path = os.path.join(args.out_dir, f"{gname}.png")
            saved = render_figure(
                out_path, panels, runs, args.smooth, args.x_min, args.x_max
            )
            if saved:
                written.append(saved)

    print(f"preset={preset} layout={args.layout} figures={len(written)}")
    for p in written:
        print(f"  wrote: {p}")

    missing_all = [t for t in all_expected_tags if t not in logged]
    if missing_all:
        print(f"missing across all runs ({len(missing_all)}): {', '.join(missing_all)}")

    if args.summary:
        print_summary(runs, all_expected_tags, args.x_min, args.x_max)

    if args.tb_url:
        print("\ntb_url:", build_tb_url([p for _, p in parsed], sorted(all_plotted_tags), args.tb_root))

    return 0 if written else 1


if __name__ == "__main__":
    sys.exit(main())
