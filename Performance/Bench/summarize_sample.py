#!/usr/bin/env python3
import re
import shutil
import subprocess
import sys
from pathlib import Path

THREAD_RE = re.compile(r"^\s*(\d+)\s+Thread_")
SAMPLE_COUNT_RE = re.compile(r"^\s*[+!:| ]*\s*(\d+)\s+")


def split_sections(lines: list[str]) -> dict[str, list[str]]:
    sections: dict[str, list[str]] = {
        "header": [],
        "call_graph": [],
        "total": [],
        "top_of_stack": [],
    }
    current = "header"
    for line in lines:
        stripped = line.strip()
        if stripped.startswith("Binary Images:"):
            break
        if stripped.startswith("Call graph:"):
            current = "call_graph"
        elif stripped.startswith("Total number in stack"):
            current = "total"
        elif stripped.startswith("Sort by top of stack"):
            current = "top_of_stack"
        sections[current].append(line)
    return sections


def filter_call_graph(lines: list[str]) -> list[str]:
    if not lines:
        return []
    blocks: list[list[str]] = []
    current_block: list[str] = []
    for line in lines[1:]:
        if THREAD_RE.match(line):
            if current_block:
                blocks.append(current_block)
            current_block = [line]
        elif current_block and line.strip():
            current_block.append(line)
    if current_block:
        blocks.append(current_block)

    kept: list[str] = [lines[0]]
    for block in blocks:
        tail = block[-1]
        if len(block) <= 5 and ("__workq_kernreturn" in tail or "start_wqthread" in tail):
            continue
        match = THREAD_RE.match(block[0])
        thread_samples = int(match.group(1)) if match else 0
        min_samples = max(5, int(thread_samples * 0.02))
        thread_lines = [block[0]]
        for frame_line in block[1:]:
            count_match = SAMPLE_COUNT_RE.match(frame_line)
            if count_match and int(count_match.group(1)) < min_samples:
                continue
            thread_lines.append(frame_line)
            if len(thread_lines) >= 35:
                break
        kept.extend(thread_lines)
        if len(kept) >= 180:
            break
    return kept


def demangle_swift(text: str) -> str:
    swift_bin = shutil.which("swift")
    if not swift_bin:
        return text
    try:
        completed = subprocess.run(
            [swift_bin, "demangle"],
            input=text,
            text=True,
            capture_output=True,
            timeout=5,
            check=False,
        )
        if completed.returncode == 0 and completed.stdout:
            return completed.stdout
    except Exception:
        pass
    return text


def summarize(raw_text: str) -> str:
    lines = raw_text.splitlines()
    sections = split_sections(lines)
    if not any(sections[key] for key in ("call_graph", "total", "top_of_stack")):
        return demangle_swift("\n".join(lines[:120]))

    output_lines: list[str] = []
    for line in sections["header"]:
        if any(line.startswith(prefix) for prefix in ("Analysis of sampling", "Process:", "Sampling process")):
            output_lines.append(line)

    if sections["call_graph"]:
        output_lines.append("")
        output_lines.extend(filter_call_graph(sections["call_graph"]))
    if sections["total"]:
        output_lines.append("")
        output_lines.extend(sections["total"][:30])
    if sections["top_of_stack"]:
        output_lines.append("")
        output_lines.extend(sections["top_of_stack"][:30])

    return demangle_swift("\n".join(output_lines))


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: summarize_sample.py <sample-output-path>", file=sys.stderr)
        return 1
    path = Path(sys.argv[1])
    raw_text = path.read_text(encoding="utf-8", errors="replace")
    print(summarize(raw_text))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
