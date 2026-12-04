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


def bootstrap_round_ratio_ci(
    round_ratios: list[float],
    resamples: int = 10_000,
    seed: int = 20260401,
) -> tuple[float, float]:
    if not round_ratios or resamples <= 0:
        return 0.0, 0.0
    if len(round_ratios) == 1:
        return round_ratios[0], round_ratios[0]
    rng = random.Random(seed)
    k = len(round_ratios)
    choices = rng.choices
    boot_medians = [
        median_of_sorted(sorted(choices(round_ratios, k=k)))
        for _ in range(resamples)
    ]
    boot_medians.sort()
    return percentile(boot_medians, 0.025), percentile(boot_medians, 0.975)


def summarize_series(values: list[float]) -> dict[str, float]:
    ordered = sorted(values)
    med = median_of_sorted(ordered)
    p25 = percentile(ordered, 0.25)
    p75 = percentile(ordered, 0.75)
    iqr = p75 - p25
    rel_iqr_pct = (iqr / med * 100.0) if med > 0 else 0.0
    spread_pct = ((ordered[-1] - ordered[0]) / med * 100.0) if med > 0 else 0.0
    return {
        "n": float(len(ordered)),
        "median": med,
        "p25": p25,
        "p75": p75,
        "iqr": iqr,
        "rel_iqr_pct": rel_iqr_pct,
        "min": ordered[0],
        "max": ordered[-1],
        "spread_pct": spread_pct,
    }


def format_median_cell(stats: dict[str, float], calls_per_iter: int) -> str:
    med = stats["median"]
    if calls_per_iter > 1:
        per_call = med / calls_per_iter
        return f"{med:.2f} ms ({per_call:.2f}/call) [{stats['p25']:.2f}–{stats['p75']:.2f}]"
    return f"{med:.2f} ms [{stats['p25']:.2f}–{stats['p75']:.2f}]"


def verify_movie_samples(
    base_rounds_samples: list[list[dict] | None],
    head_rounds_samples: list[list[dict] | None],
    tolerance: float,
) -> tuple[bool, float, str]:
    all_rounds = base_rounds_samples + head_rounds_samples
    if all(entry is None for entry in all_rounds):
        return True, 0.0, ""
    if any(not entry for entry in all_rounds):
        return False, 0.0, "missing movie_samples in one or more rounds"

    expected_frames = [int(item["frame"]) for item in all_rounds[0]]  # type: ignore[index]
    for entry in all_rounds[1:]:
        frames = [int(item["frame"]) for item in entry]  # type: ignore[union-attr]
        if frames != expected_frames:
            return False, 0.0, f"movie sample frame mismatch: {frames} vs {expected_frames}"

    max_span = 0.0
    for idx in range(len(expected_frames)):
        for channel in ("red", "green", "blue"):
            vals = [float(entry[idx][channel]) for entry in all_rounds]  # type: ignore[index]
            span = max(vals) - min(vals)
            if span > max_span:
                max_span = span
    return max_span <= tolerance, max_span, ""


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


def load_aa_spreads(path: Path | None) -> dict[str, float]:
    if path is None:
        return {}
    raw = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw, dict):
        raise ValueError(f"--aa-spreads must contain a JSON object: {path}")
    spreads: dict[str, float] = {}
    for key, value in raw.items():
        val = float(value)
        if val < 0.0:
            raise ValueError(f"Negative A/A spread for {key}: {val}")
        spreads[str(key)] = val
    return spreads


def build_report(
    rounds: list[tuple[int, dict, dict]],
    base_ref: str,
    head_ref: str,
    resamples: int = 10_000,
    seed: int = 20260401,
    land_upper_bound: float = 0.90,
    movie_tolerance: float = 3.0,
    aa_spreads: dict[str, float] | None = None,
) -> tuple[str, bool]:
    names: list[str] = []
    calls_per_iter: dict[str, int] = {}
    base_samples: dict[str, list[float]] = {}
    head_samples: dict[str, list[float]] = {}
    base_round_medians: dict[str, list[float]] = {}
    head_round_medians: dict[str, list[float]] = {}
    round_ratios: dict[str, list[float]] = {}
    base_checksums: dict[str, set[str]] = {}
    head_checksums: dict[str, set[str]] = {}
    base_movie_samples: dict[str, list[list[dict] | None]] = {}
    head_movie_samples: dict[str, list[list[dict] | None]] = {}
    spread_overrides = aa_spreads or {}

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
            b_med = float(b_item["median_ms"])
            h_med = float(h_item["median_ms"])
            if b_med <= 0.0 or h_med <= 0.0:
                raise ValueError(f"Non-positive round median in round {round_num} for {name}: {b_med} vs {h_med}")
            calls_per_iter[name] = b_calls
            base_samples.setdefault(name, []).extend(float(x) for x in b_item["samples_ms"])
            head_samples.setdefault(name, []).extend(float(x) for x in h_item["samples_ms"])
            base_round_medians.setdefault(name, []).append(b_med)
            head_round_medians.setdefault(name, []).append(h_med)
            round_ratios.setdefault(name, []).append(h_med / b_med)
            base_checksums.setdefault(name, set()).add(str(b_item["checksum"]))
            head_checksums.setdefault(name, set()).add(str(h_item["checksum"]))
            base_movie_samples.setdefault(name, []).append(b_item.get("movie_samples"))
            head_movie_samples.setdefault(name, []).append(h_item.get("movie_samples"))

    all_matched = True
    lines = [
        "### WaddlyCore A/B Benchmark Results",
        "",
        f"- Base: `{base_ref}` | Head: `{head_ref}` | Rounds: `{len(rounds)}`",
        "",
        "| Benchmark | Rounds (Samples) | Base round-med [p25–p75] | Head round-med [p25–p75] | Round Ratio [95% CI] | Delta | Gate | Verify |",
        "| --- | ---: | --- | --- | --- | ---: | --- | --- |",
    ]
    detail_lines = [
        "",
        "<details>",
        "<summary>Pooled Context, Round-Ratio Spread, and Checksums</summary>",
        "",
        "| Benchmark | Pooled Base [p25–p75] | Pooled Head [p25–p75] | Pooled Ratio | Ratio IQR / min–max | Base / Head min–max (ms) | Checksums |",
        "| --- | --- | --- | ---: | --- | --- | --- |",
    ]

    for name in names:
        b_round_stats = summarize_series(base_round_medians[name])
        h_round_stats = summarize_series(head_round_medians[name])
        ratio_stats = summarize_series(round_ratios[name])
        b_pooled_stats = summarize_series(base_samples[name])
        h_pooled_stats = summarize_series(head_samples[name])
        ci_low, ci_high = bootstrap_round_ratio_ci(
            round_ratios[name],
            resamples=resamples,
            seed=seed,
        )

        b_set = base_checksums[name]
        h_set = head_checksums[name]
        checksum_matched = len(b_set) == 1 and len(h_set) == 1 and b_set == h_set
        movie_ok, movie_max_span, movie_err = verify_movie_samples(
            base_movie_samples[name],
            head_movie_samples[name],
            tolerance=movie_tolerance,
        )
        has_movie_samples = any(
            entry is not None for entry in (base_movie_samples[name] + head_movie_samples[name])
        )
        verified = checksum_matched and movie_ok
        if not verified:
            all_matched = False

        b_sum_label = next(iter(b_set))[:12] if len(b_set) == 1 else "DRIFT"
        h_sum_label = next(iter(h_set))[:12] if len(h_set) == 1 else "DRIFT"
        if not checksum_matched:
            status = f"MISMATCH (`{b_sum_label}` vs `{h_sum_label}`)"
        elif not movie_ok:
            reason = movie_err if movie_err else f"movie Δ={movie_max_span:.2f} > {movie_tolerance:.2f}"
            status = f"MISMATCH ({reason})"
        elif has_movie_samples:
            status = f"MATCH `{b_sum_label}` (Δ≤{movie_max_span:.2f})"
        else:
            status = f"MATCH `{b_sum_label}`"

        ratio_median = ratio_stats["median"]
        ratio_iqr = ratio_stats["iqr"]
        spread_floor = max(spread_overrides[name], ratio_iqr) if name in spread_overrides else ratio_iqr
        delta_pct = (ratio_median - 1.0) * 100.0

        if not checksum_matched:
            gate = "FAIL (checksum)"
        elif not movie_ok:
            gate = "FAIL (movie)"
        elif ci_high < land_upper_bound and (1.0 - ratio_median) > spread_floor:
            gate = "LAND"
        elif ci_low > (1.0 / land_upper_bound) and (ratio_median - 1.0) > spread_floor:
            gate = "REGRESS"
        else:
            gate = "HOLD"

        calls = calls_per_iter[name]
        pooled_ratio = (
            (h_pooled_stats["median"] / b_pooled_stats["median"])
            if b_pooled_stats["median"] > 0
            else 0.0
        )
        lines.append(
            f"| `{name}` | {len(rounds)} ({int(b_pooled_stats['n'])}) "
            f"| {format_median_cell(b_round_stats, calls)} "
            f"| {format_median_cell(h_round_stats, calls)} "
            f"| {ratio_median:.3f} [{ci_low:.3f}–{ci_high:.3f}] "
            f"| {delta_pct:+.2f}% | {gate} | {status} |"
        )
        detail_lines.append(
            f"| `{name}` "
            f"| {format_median_cell(b_pooled_stats, calls)} "
            f"| {format_median_cell(h_pooled_stats, calls)} "
            f"| {pooled_ratio:.3f} "
            f"| {ratio_iqr:.3f} / {ratio_stats['min']:.3f}–{ratio_stats['max']:.3f} "
            f"| {b_pooled_stats['min']:.2f}–{b_pooled_stats['max']:.2f} / {h_pooled_stats['min']:.2f}–{h_pooled_stats['max']:.2f} "
            f"| `{', '.join(sorted(b_set))}` vs `{', '.join(sorted(h_set))}` |"
        )

    spread_source = "max(A/A spread, run ratio IQR)" if spread_overrides else "current run ratio IQR (`--aa-spreads` unset)"
    lines.extend(
        [
            "",
            f"Land rule: verify `MATCH` (movie RGB tolerance `<= {movie_tolerance:.2f}`), "
            f"round-level 95% bootstrap CI upper bound of paired `head_median/base_median` < `{land_upper_bound:.2f}` "
            f"(`{resamples}` resamples over rounds, `seed={seed}`), AND speedup `1 - ratio` > {spread_source}.",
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
    parser.add_argument("--movie-tolerance", type=float, default=3.0)
    parser.add_argument("--aa-spreads", type=Path, default=None)
    args = parser.parse_args()

    try:
        rounds = load_rounds(args.results_dir)
        aa_spreads = load_aa_spreads(args.aa_spreads)
        report, all_matched = build_report(
            rounds,
            args.base_ref,
            args.head_ref,
            resamples=args.resamples,
            seed=args.seed,
            land_upper_bound=args.land_upper_bound,
            movie_tolerance=args.movie_tolerance,
            aa_spreads=aa_spreads,
        )
    except Exception as exc:
        print(f"compare.py error: {exc}", file=sys.stderr)
        return 1

    print(report, end="")
    if args.summary is not None:
        with args.summary.open("a", encoding="utf-8") as handle:
            handle.write("\n" + report)

    if not all_matched:
        print("compare.py error: output verification failed.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
