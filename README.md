# Forge Lab for Godot 4.8

Forge Lab lets a developer or coding agent run a real Godot scene, reproduce an input sequence, inspect combat events, branch from a checkpoint, test a change, and review the result. The included game is **The Cinder Warden**, an original 3D combat sandbox.

The core is GDScript and Python standard library code. It uses a stock Godot editor binary. No engine fork, Python packages, network service, project autoload or API key is required.

## First run

Use Python 3.10 or later and Godot 4.8 stable. Open a terminal in the folder containing this file. If your operating system calls Python `python3` or `py -3`, substitute that command throughout. If Godot is outside PATH, set the environment variable `GODOT` to its full executable path or use `python forge.py --godot "/path/to/godot" doctor`. Global flags go before the command.

```sh
python forge.py import
python forge.py doctor
python forge.py run scenarios/dodge.json
python forge.py matrix scenarios/window.json
```

The first experiment checks six conditions. The second tries all 60 dodge timings against the same sweep. It should report `ok: true` with 15 successful inputs, ticks **23–37 inclusive**. The other 45 timings are expected misses. Run `python forge.py run scenarios/control.json` to confirm the unprotected hit costs 25 HP.

Run `python forge.py run scenarios/visual.json` on a computer with graphics. Open the returned `report` file in a browser to scrub through the encounter, see both timing windows and review the checks. The HTML embeds the captures and works offline.

**Play it yourself.** Import `project.godot` in the editor and press F5. Move with WASD, roll with Space, attack with J and block with K. Press P to save your input recording, then use `python forge.py run "/absolute/path/to/forge_round.json"` with the path printed by Godot. Press R to reset. [Arena guide](docs/arena.md)

## Use it with an existing game

Run this from the unpacked distribution with a trusted Godot project as the target.

```sh
python forge.py install "/path/to/game"
```

This adds only `addons/forge_lab/` and `forge.py`. It refuses to overwrite either. Change into the target project and run the following.

```sh
python forge.py import
python forge.py index
python forge.py inspect --depth 2
```

The default path is the project containing the launcher. Input filenames are relative to your working directory. Scene paths use `res://`. For node state, input playback, probes and screenshots, try the native mode first. Add a small scene adapter to expose your combat events, seeded resets and checkpoints. [Runtime integration](docs/runtime.md)

For the optional editor panel enable **Project → Project Settings → Plugins → Forge Lab**. Open a scene, choose Forge Lab in the bottom panel, then inspect a selection or preview property changes. Headless commands do not require this panel. [Scene editing](docs/editing.md)

## Connect a coding agent

Give the agent the project path and the [agent guide](AGENTS.md). A shell is enough. For an MCP client use `python` as the command and the absolute path to `forge.py` followed by `mcp` as arguments. [MCP and JSON-RPC setup](docs/agents.md) includes configuration examples, permissions and a sample request.

| Task | Command |
|---|---|
| Find nodes and InputMap actions | `python forge.py inspect res://demo/arena.tscn --depth 1` |
| Inspect source references | `python forge.py index arena` |
| Branch before a hit, then test a roll | `python forge.py plan scenarios/branch.json` |
| Check navigation, line of sight and camera | `python forge.py run scenarios/spatial.json` |
| Compare eight policies across five seeds | `python forge.py matrix scenarios/bots.json` |
| Capture an orbit view and diagnostic passes | `python forge.py plan scenarios/views.json` |
| Replay and compare a previous run | `python forge.py replay /path/to/trace.json` |
| Render a five-second silent MP4 with FFmpeg | `python forge.py clip scenarios/duel.json --stride 3` |
| Inspect a GLB using Blender | `python forge.py asset /path/to/prop.glb` |
| Create a branch and sibling Git worktree | `python forge.py worktree targeting` |

Commands return one JSON object. A successful command exits 0. A failed check or rejected edit exits 1. An invalid request, engine startup failure or exception exits 2. Each invocation gets a unique subdirectory in `.forge/`. Retain relevant artifacts before deleting old runs. This folder is excluded from Godot imports. Video capture preserves the PNGs and can use significant disk space.

## Design and limits

- Automation starts a disposable game process using a private file mailbox. It never attaches to your existing editor session. A paused scene can still have always-processing nodes. Gameplay scripts and imported assets can execute arbitrary project code. Use trusted projects and test accounts. The CLI is not a security sandbox.
- Native mode uses the project's physics and InputMap. A game-specific adapter owns its simulation state. A checkpoint covers only what that adapter saves. The demo simulates combat geometry with range and angle checks, and articulates procedural 3D meshes for display.
- Visual inspection, event comparisons and timing budgets support human review. The tool cannot infer whether a boss is fun or guarantee deterministic physics, performance on target hardware, animation quality or cross-platform pixel identity.
- [3D sensors](docs/sensors.md) cover seven query types and eight visual passes. [Blender preparation](docs/assets.md) audits animated GLBs and prepares static props. Rig creation, retargeting and automatic LOD generation are outside this release.
- The editor supports typed, guarded operations for a single scene. For multiple writers use independent Git worktrees. The add-on provides the tools for an agent to operate. It does not orchestrate LLMs or send source files to any model.

## Verification and upgrades

```sh
python -m unittest discover -s tests -v
godot --headless --script tests/test_sensors.gd
godot --audio-driver Dummy --script tests/test_sensors.gd
python tests/upgrade.py godot godot
```

The third command needs a display. The Blender round trip skips if Blender is unavailable. The last command checks two fresh imports of the same binary. Replace the second executable with a candidate to check an upgrade. Keep game-specific changes outside the managed add-on directory. [Upgrade procedure](docs/upgrading.md)

The tested baseline is Linux x86-64, Godot 4.8 stable, Compatibility renderer with Mesa software OpenGL, Python 3.12 and Blender 4.3.2. Windows, macOS, Forward+, mobile exports and newer Godot releases need separate validation.
