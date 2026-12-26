# Upgrading Godot or Forge Lab

Keep the project and the add-on in version control. Pin your current Godot editor binary so you can still run the baseline. The tool uses public Godot APIs and a versioned scenario format. Upgrades still need testing, especially when Godot changes scene serialization, animation, physics or editor APIs.

## Test an engine before opening a working project

From the full Forge Lab checkout, supply a working editor executable followed by one or more candidates.

```sh
python tests/upgrade.py /opt/godot-4.8/godot /opt/godot-next/godot --editor-tests --keep ../forge-comparison
```

Use full paths to the executable files. On macOS, use the executable inside the app bundle. Names on PATH also work. The optional `--keep` directory must be new. Without this flag, copies are discarded after the run.

For a single installation's smoke test, run `python tests/upgrade.py godot`. To check repeatability, pass the same executable twice. That tests two fresh imports on one engine and cannot establish compatibility with any other engine.

The runner copies only the included probe project, tool source, demo scripts and required fixtures into a fresh directory per binary. It leaves behind no project cache in your checkout. Each build starts with an empty import cache. Its project settings and game files are isolated, though the engines can still use normal system-wide Godot preferences. The probes are headless.

| Probe | Evidence |
| --- | --- |
| Import | The candidate can load scripts and resources in a fresh project. |
| Dodge | A correctly timed roll overlaps the incoming sweep. The trace should include the expected evade, invulnerability transitions and final health. |
| Control | An unprotected player loses 25 HP at tick 40. This detects false positives from a disabled attack. |
| Bots | Eight policies run across five seeds each. Compare parameters, assertions, selected state fields and event counts per case. |
| Optional editor suite | `--editor-tests` also checks guarded scene edits, backups, instances and script properties on disposable fixtures. |

Each build must pass its own checks. The first build is the comparison baseline. Later builds must match the selected data exactly. The runner emits JSON and exits with code 0 on success, 1 on a failed probe or divergence, and 2 on invalid arguments. A mismatch includes `first_difference` with a field path and expected and observed values, plus the tick or matrix parameters when available. Strict comparison can flag small floating-point changes. Examine the first mismatch before deciding whether to update expectations.

Engine version strings, artifact paths, timestamps and performance counters stay out of the digests. With `--keep`, investigate using `summary.json`, each `build-N/*.log`, and the corresponding `build-N/.forge/` traces. `--timeout` sets an outer per-command deadline in seconds. Individual Forge Lab commands can apply their own deadlines.

## Promote a candidate

1. Check out your actual game in a separate worktree. Use a clean import with the candidate. Run its own gameplay tests, including movement, wall collisions, boss attacks, save/load and any native extension smoke tests.
2. Rerun camera captures and visual comparisons on representative hardware. This runner does not compare pixels, GPU performance, exports or unrelated game assets.
3. Open the editor on that copy. Review scene warnings and any reserialization diff. Try a small change in the Forge Lab panel and verify editor undo. Recheck third-party plugins, platform exports and profiling independently.
4. Commit mechanical engine migrations separately from intentional gameplay or art changes. Keep the old engine and branch available until you accept the new results.

## Replace the add-on

Record the current add-on release and any local changes. In a clean branch, replace the managed `addons/forge_lab/` directory and top-level `forge.py` launcher together. Review and reapply intentional local customizations with Git. Keep game-specific adapters, assets, scenarios and policy code outside the managed directory. The installer deliberately refuses to overwrite an existing installation. Reimport and verify your game before merging.

To isolate future compatibility work, inspect `addons/forge_lab/editor/` for scene serialization and undo, `addons/forge_lab/runtime.gd` for the Godot runtime boundary, and `addons/forge_lab/cli/` for process handling, experiment schemas and reporting. Keep scenario fixtures stable during an engine comparison.
