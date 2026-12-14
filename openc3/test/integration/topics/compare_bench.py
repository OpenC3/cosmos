# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

"""Summarize bench_results.jsonl written by the topic routing benchmarks.

Prints a markdown table per language with the median of each metric for each
label and the change of the last label relative to the first.

Usage:
    python compare_bench.py [results.jsonl] [--labels before,after]
"""

import argparse
import json
import os
import statistics
from collections import defaultdict


DEFAULT_RESULTS = os.path.join(os.path.dirname(__file__), "bench_results.jsonl")
# Metrics where a smaller number is better
SMALLER_IS_BETTER = ("us_per_op", "us_per_poll", "p50_ms", "p95_ms")
META = ("language", "label", "scenario", "run")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("results", nargs="?", default=DEFAULT_RESULTS)
    parser.add_argument("--labels", help="Comma separated labels to compare, in order (default: all, in file order)")
    args = parser.parse_args()

    # data[language][scenario][metric][label] -> [values]
    data = defaultdict(lambda: defaultdict(lambda: defaultdict(lambda: defaultdict(list))))
    labels = []
    with open(args.results) as file:
        for line in file:
            if not line.strip():
                continue
            result = json.loads(line)
            if result["label"] not in labels:
                labels.append(result["label"])
            for metric, value in result.items():
                if metric not in META:
                    data[result["language"]][result["scenario"]][metric][result["label"]].append(value)
    if args.labels:
        labels = args.labels.split(",")

    for language, scenarios in data.items():
        print(f"\n### {language}\n")
        header = ["scenario", "metric"] + labels + (["change"] if len(labels) > 1 else [])
        print("| " + " | ".join(header) + " |")
        print("|" + "---|" * len(header))
        for scenario, metrics in scenarios.items():
            for metric, by_label in metrics.items():
                medians = [statistics.median(by_label[label]) if by_label.get(label) else None for label in labels]
                row = [scenario, metric] + [f"{median:,.3f}" if median is not None else "-" for median in medians]
                if len(labels) > 1:
                    first, last = medians[0], medians[-1]
                    if first and last is not None:
                        change = (last - first) / first * 100
                        better = change < 0 if metric in SMALLER_IS_BETTER else change > 0
                        row.append(f"{change:+.1f}%{' (better)' if better and abs(change) >= 5 else ''}")
                    else:
                        row.append("-")
                print("| " + " | ".join(row) + " |")


if __name__ == "__main__":
    main()
