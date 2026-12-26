"""Full runs.

Question: Do gates run the whole test suite where the diff asked for less (Karar 42a, 2026-12-26)?
Source: the run log scripts/slice/gate.sh writes, <git common dir>/acef/gate-runs.jsonl (or sources.gate_runs); all worktrees of this machine's clone, not runs on another machine
Rule: more than max_above full runs in the window whose due scope was lighter (docs or affected); one alert per host with the reasons the callers gave. A run counts when a command of the full scope started, not when it was only asked for. Full runs without --base have no derived scope: counted apart as unknown, never as needless
Threshold: max_above=3, window_days=7
Owner: coordinator
Scope: acef
Kind: budget
Tags: testscope,method
"""
import datetime as dt

import _lib

DEFAULTS = {"max_above": 3, "window_days": 7}


def detect(ctx):
    s = ctx.settings
    runs = _lib.full_runs(ctx, ctx.now - dt.timedelta(days=s["window_days"]), ctx.now)
    if runs is None:
        raise ctx.Skip("no source: gate_runs")
    text = f"full test runs in {s['window_days']} days: {_lib.full_runs_text(runs)}"
    if len(runs["above"]) > s["max_above"]:
        return [{"subject": "needless-full", "evidence": runs["path"], "summary": text}]
    ctx.note(text)
    ctx.clear("needless-full")
    return []
