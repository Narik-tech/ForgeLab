#!/usr/bin/env python3
"""Compare a fixed set of gameplay probes across isolated, freshly imported builds."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SCENARIOS = (("run", "dodge"), ("run", "control"), ("matrix", "bots"))


def checkout(target: Path) -> None:
    # An allowlist prevents accidentally copying caches, personal projects or
    # generated training assets. Keep sibling .uid files where available.
    target.mkdir()
    for filename in ("project.godot", "forge.py"):
        shutil.copy2(ROOT / filename, target / filename)
    addon = Path("addons/forge_lab")
    shutil.copytree(ROOT / addon, target / addon,
                    ignore=shutil.ignore_patterns("__pycache__", "*.pyc", ".forge", ".godot"))
    for directory, files in (
        ("demo", ["arena.tscn", "arena.gd", "art.gd", "hud.gd"]),
        ("scenarios", [".gdignore"] + [f"{name}.json" for _, name in SCENARIOS]),
        ("tests", [".gdignore", "test_edit.py"]),
    ):
        (target / directory).mkdir()
        for filename in files:
            if filename == ".gdignore":
                (target / directory / filename).touch()
                continue
            source = ROOT / directory / filename
            shutil.copy2(source, target / directory / filename)
            uid = source.with_name(source.name + ".uid")
            if uid.is_file():
                shutil.copy2(uid, target / directory / uid.name)


def projection(data: dict, matrix: bool) -> dict:
    """Whitelist repeatable output. Engine metadata, timing and paths stay out."""
    if matrix:
        if not data["rows"] or len(data["rows"]) != data["summary"]["total"]:
            raise ValueError("Incomplete matrix output")
        return {"rows": [{key: row[key] for key in ("params", "ok", "state", "events")}
                         for row in data["rows"]]}
    return {key: data[key] for key in (
        "version", "physics_hz", "mode", "events", "samples", "keyframes", "state", "ok")}


def digest(data) -> str:
    normalized = json.dumps(data, sort_keys=True, separators=(",", ":"), allow_nan=False)
    return hashlib.sha256(normalized.encode()).hexdigest()


def difference(before, after, path="$"):
    """Return a compact first semantic difference, including the case or tick."""
    if type(before) is type(after):
        if isinstance(before, dict):
            for key in [*before, *(k for k in after if k not in before)]:
                if key not in before or key not in after:
                    return {"field": f"{path}.{key}", "missing": "baseline" if key not in before else "candidate"}
                diff = difference(before[key], after[key], f"{path}.{key}")
                if diff:
                    return diff
            return None
        if isinstance(before, list):
            for i, (a, b) in enumerate(zip(before, after)):
                diff = difference(a, b, f"{path}[{i}]")
                if diff:
                    if isinstance(a, dict):
                        for key in ("tick", "params"):
                            if key in a:
                                diff[key] = a[key]
                    return diff
            return difference(len(before), len(after), f"{path}.length")
        if before == after and str(before) == str(after):
            return None
    return {"field": path, "expected": before, "actual": after}


def run_build(exe: str, target: Path, timeout: int, editor_tests: bool):
    item = {"engine": exe, "ok": False, "cases": {}}
    results = {}
    try:
        checkout(target)
        engine = str(Path(shutil.which(exe) or exe).resolve(strict=True))
        env = dict(os.environ, GODOT=engine, PYTHONDONTWRITEBYTECODE="1")

        def execute(label, args, structured=True):
            completed = subprocess.run(args, cwd=target, env=env, capture_output=True,
                                       text=True, errors="replace", timeout=timeout)
            (target / f"{label}.log").write_text(completed.stdout + completed.stderr, encoding="utf8")
            if not structured:
                if completed.returncode:
                    raise RuntimeError(f"{label} failed: {completed.stderr[-1000:]}")
                return completed.stdout.strip()
            try:
                result = json.loads(completed.stdout)
            except json.JSONDecodeError:
                raise RuntimeError(f"{label} returned no JSON: "
                                   f"{completed.stdout[-500:]} {completed.stderr[-500:]}") from None
            if completed.returncode or not result.get("ok"):
                # Preserve the failing trace when the scenario itself failed its checks.
                if not (result.get("trace") or result.get("matrix")):
                    raise RuntimeError(f"{label} failed: {str(result.get('error', result))[-1000:]}")
                result["ok"] = False
            return result

        item["version"] = execute("version", [engine, "--version"], False)
        cli = [sys.executable, "forge.py", "--godot", engine]
        execute("import", cli + ["import"])
        item["imported"] = True
        if editor_tests:
            execute("editor", [sys.executable, "tests/test_edit.py", "-v"], False)
            item["editor_tests"] = True
        for operation, case in SCENARIOS:
            result = execute(case, cli + [operation, f"scenarios/{case}.json"])
            matrix = operation == "matrix"
            source = Path(result["matrix" if matrix else "trace"])
            data = projection(json.loads(source.read_text(encoding="utf8")), matrix)
            details = {"ok": result["ok"], "sha256": digest(data)}
            if matrix:
                details["count"] = len(data["rows"])
            results[case] = data
            item["cases"][case] = details
        item["ok"] = all(c["ok"] for c in item["cases"].values())
    except (OSError, ValueError, KeyError, RuntimeError, subprocess.SubprocessError) as exc:
        item["error"] = str(exc)
    return item, results


def compare(args, folder):
    builds = []
    baseline = {}
    for i, engine in enumerate(args.engines):
        build, results = run_build(engine, folder / f"build-{i}", args.timeout, args.editor_tests)
        if i == 0:
            baseline = results
        else:
            for case, current in results.items():
                if case not in baseline:
                    build["ok"] = False
                    build["cases"][case]["error"] = "Baseline unavailable"
                    continue
                change = difference(baseline[case], current)
                if change:
                    build["ok"] = False
                    build["cases"][case]["first_difference"] = change
        builds.append(build)
    return {"ok": all(b["ok"] for b in builds), "builds": builds}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("engines", nargs="+", metavar="GODOT", help="Baseline executable, then candidate(s)")
    parser.add_argument("--editor-tests", action="store_true", help="Also run the scene edit integration suite")
    parser.add_argument("--timeout", type=int, default=180, help="Per-subprocess timeout in seconds")
    parser.add_argument("--keep", type=Path, metavar="NEW_DIRECTORY", help="Retain isolated projects and logs")
    args = parser.parse_args()
    if args.timeout <= 0:
        parser.error("--timeout must be positive")
    if args.keep:
        folder = args.keep.resolve()
        if folder.is_relative_to(ROOT / "addons"):
            parser.error("Keep test copies outside addons")
        try:
            folder.mkdir(parents=True)
        except OSError as exc:
            parser.error(str(exc))
        (folder / ".gdignore").touch()
        summary = compare(args, folder)
        summary["retained"] = str(folder)
        (folder / "summary.json").write_text(json.dumps(summary, indent=2), encoding="utf8")
    else:
        with tempfile.TemporaryDirectory(prefix="forge-upgrade-") as temp:
            summary = compare(args, Path(temp))
    print(json.dumps(summary, indent=2))
    return 0 if summary["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
