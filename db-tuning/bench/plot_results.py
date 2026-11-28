"""Charts for README.md from results/*/summary.json.

Usage: uv run --with matplotlib python bench/plot_results.py
"""

import json
from pathlib import Path

import matplotlib

matplotlib.use("Agg")

import matplotlib.pyplot as plt  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
RESULTS = ROOT / "results"
OUTPUT = ROOT / "docs" / "images"

SURFACE = "#fcfcfb"
TEXT = "#0b0b0b"
TEXT_SECONDARY = "#52514e"
GRID = "#e4e3df"
BASELINE = "#9a9893"
SERIES = ["#2a78d6", "#eb6834"]

plt.rcParams.update({
    "figure.facecolor": SURFACE,
    "axes.facecolor": SURFACE,
    "axes.edgecolor": GRID,
    "axes.labelcolor": TEXT_SECONDARY,
    "axes.titlecolor": TEXT,
    "axes.titlesize": 12,
    "axes.titleweight": "bold",
    "axes.titlelocation": "left",
    "xtick.color": TEXT_SECONDARY,
    "ytick.color": TEXT_SECONDARY,
    "font.size": 10,
    "legend.frameon": False,
})


def load(name: str) -> dict:
    return json.loads((RESULTS / name / "summary.json").read_text())


def fmt(value: float) -> str:
    if value >= 100:
        return f"{value:,.0f}".replace(",", " ")
    return f"{value:.1f}" if value >= 10 else f"{value:.2g}"


def style(axis: plt.Axes) -> None:
    axis.grid(True, axis="y", color=GRID, linewidth=0.8)
    axis.set_axisbelow(True)
    for side in ("top", "right", "left"):
        axis.spines[side].set_visible(False)
    axis.tick_params(length=0)


def grouped_bars(axis: plt.Axes, labels: list[str], series: dict[str, list[float]], log: bool) -> None:
    width = 0.36
    for i, (name, values) in enumerate(series.items()):
        offset = (i - (len(series) - 1) / 2) * (width + 0.04)
        positions = [x + offset for x in range(len(labels))]
        bars = axis.bar(positions, values, width, color=SERIES[i], label=name)
        axis.bar_label(bars, labels=[fmt(v) for v in values], padding=2, fontsize=8, color=TEXT_SECONDARY)
    axis.set_xticks(range(len(labels)), labels=labels)
    top = max(max(values) for values in series.values())
    if log:
        axis.set_yscale("log")
        axis.set_ylim(top=top * 3)
    else:
        axis.set_ylim(top=top * 1.15)
    style(axis)
    axis.legend(loc="lower left", bbox_to_anchor=(0, 1.0), ncols=len(series), borderaxespad=0.2)


def save(figure: plt.Figure, name: str) -> None:
    figure.tight_layout()
    figure.savefig(OUTPUT / name, dpi=150)
    plt.close(figure)


def throughput() -> None:
    versions = [("v0\nbaseline", "v0"), ("v1\npartitions", "v1"), ("v2\nquery + index", "v2"), ("v3\nasync commit", "v3")]
    values = [load(f"{v}_closed")["events_per_s"] for _, v in versions]
    figure, axis = plt.subplots(figsize=(8, 4))
    colors = [BASELINE] + [SERIES[0]] * (len(values) - 1)
    bars = axis.bar(range(len(values)), values, 0.55, color=colors)
    axis.bar_label(bars, labels=[fmt(v) for v in values], padding=2, fontsize=9, color=TEXT)
    axis.set_ylim(top=max(values) * 1.12)
    axis.set_xticks(range(len(values)), labels=[label for label, _ in versions])
    axis.set_ylabel("events/s")
    axis.set_title("Max throughput (closed loop, 32 clients, 2 CPU)")
    style(axis)
    save(figure, "throughput.png")


def p99_3000() -> None:
    versions = [("v0", "v0"), ("v1", "v1"), ("v2", "v2"), ("v3", "v3")]
    runs = [load(f"{v}_rate3000") for _, v in versions]
    figure, axis = plt.subplots(figsize=(8, 4.2))
    grouped_bars(axis, ["v0\nbaseline", "v1\npartitions", "v2\nquery + index", "v3\nasync commit"], {
        "api_accept": [r["api_accept"]["p99"] for r in runs],
        "process_deliver": [r["process_deliver"]["p99"] for r in runs],
    }, log=True)
    axis.set_ylabel("p99, ms (log scale)")
    axis.set_title("p99 latency at 3 000 events/s", pad=26)
    save(figure, "p99_3000.png")


def retention() -> None:
    runs = {"v0 DELETE": load("v0_retention")["retention"], "v1 DROP PARTITION": load("v1_retention")["retention"]}
    figure, (left, right) = plt.subplots(1, 2, figsize=(8, 3.6))
    labels = list(runs)
    for axis, values, title, unit in [
        (left, [r["duration_s"] + r["vacuum_s"] for r in runs.values()], "Delete one day (incl. VACUUM), log scale", "s"),
        (right, [r["process_deliver"]["p99"] for r in runs.values()], "p99 of live traffic while deleting, log scale", "ms"),
    ]:
        bars = axis.bar(range(2), values, 0.5, color=[BASELINE, SERIES[0]])
        axis.bar_label(bars, labels=[f"{fmt(v)} {unit}" for v in values], padding=2, fontsize=9, color=TEXT)
        axis.set_xticks(range(2), labels=labels)
        axis.set_yscale("log")
        axis.set_ylim(top=max(values) * 3)
        axis.set_title(title, fontsize=10)
        style(axis)
        axis.yaxis.set_visible(False)
        axis.grid(False)
    save(figure, "retention.png")


def pooling() -> None:
    runs = [load("v0_rate3000_c180"), load("v4_rate3000_c180"), load("v4_rate3000_c400")]
    figure, axis = plt.subplots(figsize=(8, 4.2))
    grouped_bars(axis, ["180 clients\ndirect", "180 clients\nPgBouncer", "400 clients\nPgBouncer"], {
        "api_accept": [r["api_accept"]["p99"] for r in runs],
        "process_deliver": [r["process_deliver"]["p99"] for r in runs],
    }, log=False)
    axis.set_ylabel("p99, ms")
    axis.set_title("Connection pooling: p99 at 3 000 events/s", pad=26)
    save(figure, "pooling.png")


def replica() -> None:
    names = ["v0_split_rate4500", "v5_rate4500", "v0_4cpu_rate4500"]
    writers = [load(f"{n}/writer") for n in names]
    readers = [load(f"{n}/reader") for n in names]
    figure, axis = plt.subplots(figsize=(8, 4.2))
    grouped_bars(axis, ["primary 2 CPU\n(no replica)", "primary 2 CPU\n+ replica 2 CPU", "one primary\n4 CPU"], {
        "writes (worker) p99": [w["deliver"]["p99"] for w in writers],
        "recipient reads p99": [r["read"]["p99"] for r in readers],
    }, log=True)
    axis.set_ylabel("p99, ms (log scale)")
    axis.set_title("Read replica at 4 500 events/s", pad=26)
    save(figure, "replica.png")


def main() -> None:
    OUTPUT.mkdir(parents=True, exist_ok=True)
    throughput()
    p99_3000()
    retention()
    pooling()
    replica()


if __name__ == "__main__":
    main()
