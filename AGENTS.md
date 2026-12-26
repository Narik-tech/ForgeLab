# Working with Forge Lab

Run commands from the project root. If necessary replace `python` with `python3`. The `GODOT` environment variable selects the editor executable. Do a fresh `python forge.py import` after installing or changing imported assets.

1. Locate the scene and its consumers with `python forge.py index <term>`. Check runtime nodes using `python forge.py inspect res://path.tscn --depth 2`. Use `edit` with `schema: true` and no operations to inspect the saved scene.
2. Write a small JSON scenario for the reported behavior and an unmodified control. Run both before touching the implementation. Check absolute tick numbers, input durations and the target of each damage event.
3. For a timing issue, branch from one tick before the earliest varied input or sweep the relevant range with `matrix`. For geometry, collect a query plus an image when possible. Keep output small with `depth`, `limit`, selected fields and event filters.
4. Preview authored changes before committing, use the preview's hash, check the Git diff and avoid overwriting unsaved work. Reopen live sessions after file changes. Store project adapters alongside the game. Keep framework upgrades separate from game changes.
5. Rerun the original reproduction, control, neighboring boundary cases and associated tests. Use `replay` to compare the original trace. Investigate unexpected changes. A successful run with no assertions establishes only that it executed.
6. Report the command, engine, seed, observed ticks and artifact paths. Distinguish scripted bot outcomes from human balance data and wall time from actual frame rate. Avoid committing generated `.forge/` data.

In the demo use `scenarios/control.json`, `dodge.json`, `window.json`, `spatial.json`, `bots.json` and `branch.json` as patterns. See `docs/runtime.md` for the contract. Live sessions pause between operations. They do not share state with F5.
