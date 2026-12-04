#!/usr/bin/env python3
import argparse
import json
import math
import random
import re
import sys
from pathlib import Path

ROUND_FILE_RE = re.compile(r"^round-(\d+)-(base|head)\.json$")


def percentile(sorted_values: list[float], fraction: float) -> float:
    if not sorted_values:
        return 0.0
    if len(sorted_values) == 1:
        return sorted_values[0]
    clamped = min(max(fraction, 0.0), 1.0)
    pos = clamped * (len(sorted_values) - 1)
    low = math.floor(pos)
    high = math.ceil(pos)
    if low == high:
        return sorted_values[low]
    weight = pos - low
    return sorted_values[low] * (1.0 - weight) + sorted_values[high] * weight


def median_of_sorted(sorted_values: list[float]) -> float:
    n = len(sorted_values)
    if n == 0:
        return 0.0
    mid = n // 2
    if n % 2 == 1:
        return sorted_values[mid]
    return (sorted_values[mid - 1] + sorted_values[mid]) * 0.5


def bootstrap_median_ratio_ci(
    base_samples: list[float],
    head_samples: list[float],
    resamples: int = 10_000,
    seed: int = 20260401,
) -> tuple[float, float]:
    if not base_samples or not head_samples or resamples <= 0:
        return 0.0, 0.0
    rng = random.Random(seed)
    n_base = len(base_samples)
    n_head = len(head_samples)
    ratios: list[float] = []
    choices = rng.choices
    for _ in range(resamples):
        b_med = median_of_sorted(sorted(choices(base_samples, k=n_base)))
        if b_med <= 0.0:
            continue
        h_med = median_of_sorted(sorted(choices(head_samples, k=n_head)))
        ratios.append(h_med / b_med)
    if not ratios:
        return 0.0, 0.0
    ratios.sort()
    return percentile(ratios, 0.025), percentile(ratios, 0.975)


def summarize_samples(samples: list[float], round_medians: list[float]) -> dict[str, float]:
    ordered = sorted(samples)
    med = median_of_sorted(ordered)
    p25 = percentile(ordered, 0.25)
    p75 = percentile(ordered, 0.75)
    iqr = p75 - p25
    rel_iqr_pct = (iqr / med * 100.0) if med > 0 else 0.0
    rm_min = min(round_medians)
    rm_max = max(round_medians)
    round_spread_pct = ((rm_max - rm_min) / med * 100.0) if med > 0 else 0.0
    return {
        "n": float(len(ordered)),
        "median": med,
        "p25": p25,
        "p75": p75,
        "iqr": iqr,
        "rel_iqr_pct": rel_iqr_pct,
        "min": ordered[0],
        "max": ordered[-1],
        "round_spread_pct": round_spread_pct,
    }


def format_median_cell(stats: dict[str, float], calls_per_iter: int) -> str:
    med = stats["median"]
    if calls_per_iter > 1:
        per_call = med / calls_per_iter
        return f"{med:.2f} ms ({per_call:.2f}/call) [{stats['p25']:.2f}–{stats['p75']:.2f}]"
    return f"{med:.2f} ms [{stats['p25']:.2f}–{stats['p75']:.2f}]"


def load_rounds(results_dir: Path) -> list[tuple[int, dict, dict]]:
    paired: dict[int, dict[str, Path]] = {}
    for path in results_dir.iterdir():
        if not path.is_file():
            continue
        match = ROUND_FILE_RE.match(path.name)
        if not match:
            continue
        round_num = int(match.group(1))
        side = match.group(2)
        paired.setdefault(round_num, {})[side] = path

    if not paired:
        raise ValueError(f"No round-*-{{base,head}}.json files found in {results_dir}")

    rounds: list[tuple[int, dict, dict]] = []
    for round_num in sorted(paired):
        entry = paired[round_num]
        if "base" not in entry or "head" not in entry:
            raise ValueError(f"Incomplete round {round_num}: found sides {sorted(entry)}")
        base_data = json.loads(entry["base"].read_text(encoding="utf-8"))
        head_data = json.loads(entry["head"].read_text(encoding="utf-8"))
        rounds.append((round_num, base_data, head_data))
    return rounds


def build_report(
    rounds: list[tuple[int, dict, dict]],
    base_ref: str,
    head_ref: str,
    resamples: int = 10_000,
    seed: int = 20260401,
    land_upper_bound: float = 0.90,
) -> tuple[str, bool]:
    names: list[str] = []
    calls_per_iter: dict[str, int] = {}
    base_samples: dict[str, list[float]] = {}
    head_samples: dict[str, list[float]] = {}
    base_round_medians: dict[str, list[float]] = {}
    head_round_medians: dict[str, list[float]] = {}
    base_checksums: dict[str, set[str]] = {}
    head_checksums: dict[str, set[str]] = {}

    for round_num, base_json, head_json in rounds:
        base_map = {item["name"]: item for item in base_json["benchmarks"]}
        head_map = {item["name"]: item for item in head_json["benchmarks"]}
        if set(base_map) != set(head_map):
            raise ValueError(f"Round {round_num} benchmark mismatch: {sorted(base_map)} vs {sorted(head_map)}")
        if not names:
            names = [item["name"] for item in base_json["benchmarks"]]
        for name in names:
            b_item = base_map[name]
            h_item = head_map[name]
            b_calls = int(b_item.get("calls_per_iter", 1))
            h_calls = int(h_item.get("calls_per_iter", 1))
            if b_calls != h_calls:
                raise ValueError(f"calls_per_iter mismatch for {name}: {b_calls} vs {h_calls}")
            calls_per_iter[name] = b_calls
            base_samples.setdefault(name, []).extend(float(x) for x in b_item["samples_ms"])
            head_samples.setdefault(name, []).extend(float(x) for x in h_item["samples_ms"])
            base_round_medians.setdefault(name, []).append(float(b_item["median_ms"]))
            head_round_medians.setdefault(name, []).append(float(h_item["median_ms"]))
            base_checksums.setdefault(name, set()).add(str(b_item["checksum"]))
            head_checksums.setdefault(name, set()).add(str(h_item["checksum"]))

    all_matched = True
    lines = [
        "### WaddlyCore A/B Benchmark Results",
        "",
        f"- Base: `{base_ref}` | Head: `{head_ref}` | Rounds: `{len(rounds)}`",
        "",
        "| Benchmark | Samples (Rounds) | Base median [p25–p75] | Head median [p25–p75] | Ratio [95% CI] | Delta | Gate | Checksum |",
        "| --- | ---: | --- | --- | --- | ---: | --- | --- |",
    ]
    detail_lines = [
        "",
        "<details>",
        "<summary>Spread, Min/Max, and SHA-256 Checksums</summary>",
        "",
        "| Benchmark | Base IQR% / Round-spread% | Head IQR% / Round-spread% | Base min–max (ms) | Head min–max (ms) | Base checksum | Head checksum |",
        "| --- | --- | --- | --- | --- | --- | --- |",
    ]

    for name in names:
        b_stats = summarize_samples(base_samples[name], base_round_medians[name])
        h_stats = summarize_samples(head_samples[name], head_round_medians[name])
        ci_low, ci_high = bootstrap_median_ratio_ci(
            base_samples[name],
            head_samples[name],
            resamples=resamples,
            seed=seed,
        )
        b_set = base_checksums[name]
        h_set = head_checksums[name]
        matched = len(b_set) == 1 and len(h_set) == 1 and b_set == h_set
        if not matched:
            all_matched = False
        b_sum_label = next(iter(b_set))[:12] if len(b_set) == 1 else "DRIFT"
        h_sum_label = next(iter(h_set))[:12] if len(h_set) == 1 else "DRIFT"
        status = f"MATCH `{b_sum_label}`" if matched else f"MISMATCH (`{b_sum_label}` vs `{h_sum_label}`)"

        ratio = (h_stats["median"] / b_stats["median"]) if b_stats["median"] > 0 else 0.0
        delta_pct = (ratio - 1.0) * 100.0 if b_stats["median"] > 0 else 0.0
        if not matched:
            gate = "FAIL (checksum)"
        elif ci_high < land_upper_bound:
            gate = "LAND"
        elif ci_low > (1.0 / land_upper_bound):
            gate = "REGRESS"
        else:
            gate = "HOLD"

        calls = calls_per_iter[name]
        lines.append(
            f"| `{name}` | {int(b_stats['n'])} ({len(rounds)}) "
            f"| {format_median_cell(b_stats, calls)} "
            f"| {format_median_cell(h_stats, calls)} "
            f"| {ratio:.3f} [{ci_low:.3f}–{ci_high:.3f}] "
            f"| {delta_pct:+.2f}% | {gate} | {status} |"
        )
        detail_lines.append(
            f"| `{name}` "
            f"| {b_stats['rel_iqr_pct']:.1f}% / {b_stats['round_spread_pct']:.1f}% "
            f"| {h_stats['rel_iqr_pct']:.1f}% / {h_stats['round_spread_pct']:.1f}% "
            f"| {b_stats['min']:.2f}–{b_stats['max']:.2f} "
            f"| {h_stats['min']:.2f}–{h_stats['max']:.2f} "
            f"| `{', '.join(sorted(b_set))}` | `{', '.join(sorted(h_set))}` |"
        )

    lines.extend(
        [
            "",
            f"Land rule: checksum `MATCH` and 95% bootstrap CI upper bound of Head/Base median ratio < `{land_upper_bound:.2f}` "
            f"(`{resamples}` resamples, `seed={seed}`).",
        ]
    )
    detail_lines.extend(["", "</details>"])
    lines.extend(detail_lines)
    return "\n".join(lines) + "\n", all_matched


def main() -> int:
    parser = argparse.ArgumentParser(description="Compare interleaved A/B benchmark JSON outputs.")
    parser.add_argument("--results-dir", required=True, type=Path)
    parser.add_argument("--base-ref", required=True)
    parser.add_argument("--head-ref", required=True)
    parser.add_argument("--summary", type=Path, default=None)
    parser.add_argument("--resamples", type=int, default=10_000)
    parser.add_argument("--seed", type=int, default=20260401)
    parser.add_argument("--land-upper-bound", type=float, default=0.90)
    args = parser.parse_args()

    try:
        rounds = load_rounds(args.results_dir)
        report, all_matched = build_report(
            rounds,
            args.base_ref,
            args.head_ref,
            resamples=args.resamples,
            seed=args.seed,
            land_upper_bound=args.land_upper_bound,
        )
    except Exception as exc:
        print(f"compare.py error: {exc}", file=sys.stderr)
        return 1

    print(report, end="")
    if args.summary is not None:
        with args.summary.open("a", encoding="utf-8") as handle:
            handle.write("\n" + report)

    if not all_matched:
        print("compare.py error: output checksum mismatch detected.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
