# Runtime contract v1

## Add checks to an existing project

Begin by running `python forge.py inspect res://scenes/level.tscn --depth 2`. Look for scene-relative paths and InputMap actions. Save a scenario such as the one below as a JSON file, adjust its scene, action and node names, and run `python forge.py run my_test.json`.

```json
{
  "version": 1,
  "name": "Roll past the pillar",
  "scene": "res://scenes/level.tscn",
  "native": true,
  "watch": {"hp":"Player:health", "position":"Player:global_position"},
  "ticks": 75,
  "sample": 1,
  "inputs": [
    {"action":"move_left", "tick":10, "duration":24},
    {"action":"dodge", "tick":14}
  ],
  "probes": [
    {"name":"contact", "kind":"camera", "tick":28, "target":"Boss", "height":1.5}
  ],
  "checks": [
    {"field":"watch.hp", "tick":28, "gt":0},
    {"probe":"contact.clear_view", "eq":true}
  ]
}
```

The scene starts at tick 0. Input ticks are one-based and absolute. A hold occupies ticks `tick` through `tick + duration - 1`, with strength in (0, 1]. Overlapping holds for the same action are rejected. Zero inputs means no agent-held buttons. Each step request must fully contain its input intervals. To hold across requests, start the next interval on the next tick. Adjacent holds count as one continuous press.

### Native mode

Any root without `lab_step` uses native mode. The runner instantiates the saved scene, uses Godot's physics loop, stages InputMap actions between frames, and pauses between requests. Native mode supports Input polling including just-pressed and just-released edges. It does not synthesize device events for `_input`, mouse motion, raw key polling, or platform-specific input callbacks. Avoid touching controls during rendered tests. Use a test scene that boots without menus, network access or save dependencies.

The launcher reads the configured physics rate from project.godot and uses fixed rendering FPS at that rate. Keep the rate and engine time scale constant during the scenario. Scene changes, a game-managed pause, autoload state, random number sources and nodes that process while paused need game-specific handling. Real physics results can vary across runs. The launcher cannot take arbitrary engine snapshots. Native mode ignores adapter options.

`watch` adds a dictionary to the returned state. Map identifiers to a relative node path and a single property separated by a colon. Use `.:health` for a root property. Vector and color values become numeric arrays. Non-scalar complex properties can be represented as short strings. Watched properties must exist at scene open. They return null if the node disappears later.

Optionally implement `lab_state() -> Dictionary` for a compact, JSON-friendly observation, and `lab_events() -> Array` to drain events for each native tick. Keep state queries side-effect free. Each event needs a string `kind`. The runner stamps it with the observed tick. An event can carry the attacking move, player ID, damage source, combo state, parry window, root displacement or hitbox identity.

### Controlled adapter mode

For fast combat search, separate game rules from presentation. The demo's `demo/arena.gd` is a complete example. Add the following methods to the root of a dedicated test scene. Have them call the same game code used by your live controller.

| Method | Purpose |
|---|---|
| `lab_reset(options: Dictionary) -> void` | Apply the starting position, seed and other scene-specific options. Called after the scene enters the tree. |
| `lab_actions() -> Array` | Optionally return allowed action names. The runner rejects unknown inputs if the list is nonempty. |
| `lab_step(actions: Dictionary) -> Array` | Selects adapter mode. Advance exactly one game tick using the supplied action strengths. Return an array of events or an empty array. |
| `lab_state() -> Dictionary` | Produce a compact observation using strings, numbers, booleans, arrays and dictionaries. Keep the full mutable model separate. |
| `lab_save() -> Dictionary` | Return the complete logical state including timers, queued inputs, positions, targets and each random stream. |
| `lab_load(data: Dictionary) -> void` | Restore the model and synchronize transforms and UI immediately. |

Only `lab_step` is required to switch modes. Both save and load are required to branch. Checkpoints live inside a single game process. Open a new scene to clear them. Up to 32 names are supported. Store value data only. Object references are not cloned. The tree stays paused during adapter stepping, so timers, physics bodies and animations do not advance automatically. Explicitly synchronize the model and its visual proxies. Kinematic bodies can keep their last integrated physics pose while paused. Use native mode to test actual physics controllers.

## Experiments

A version 1 scenario accepts `name`, `scene`, `options`, `native`, `watch`, `ticks`, `inputs`, `sample`, `probes`, `checks`, `captures` and `render_each`. Only ticks are required, from 1 to 100,000. Omitting the scene selects the project main scene. The runner re-instantiates it on each open. Do not rely on autoloads or external data resetting when that happens.

- Sampling defaults to roughly 500 observations for long runs, with per-tick sampling for short runs. Use 0 for final state and requested keyframes only. Probes, field checks and captures split a run into sections. Each section samples from its own start and includes its end.
- Checks compare one state `field`, filtered `event` count, performance `metric` or named `probe` result using one of `eq`, `ne`, `lt`, `lte`, `gt`, `gte` or `in`. Dot paths traverse objects and numeric array indices. A field defaults to the final state. Events count across all ticks unless an exact tick is supplied. Use `where` to filter event fields by equality. Missing fields are errors. Use bounds for floating point data.
- Probes take a unique name, tick and [query arguments](sensors.md). Use a check like `{"probe":"view.clear_view","eq":true}`. The JSON trace includes the underlying hit details.
- Captures take a tick and a pass, with optional camera arguments. Use `"captures":[{"tick":40,"pass":"color"},{"tick":40,"pass":"collision"}]`. A capture or `render_each:true` automatically launches graphics. A desktop display and a supported driver are required. Use `--render` to start graphics even without captures.
- A matrix combines `base` with the Cartesian product of `vary` entries. Each key must exist in base. Values are arrays or integer ranges with an exclusive stop. `fields` selects state values for the result rows. Up to 10,000 cases share one child process. The scene is recreated per case. Samples and captures are omitted. By default all checks must pass in every case. For a single axis, `expect_pass` instead verifies the precise list of values for which the checks should pass. See `scenarios/window.json`.
- `replay` reruns a saved trace and compares scene, tick rate, mode, events, samples, keyframes, final state and probes in that order. It returns the first differing section and corresponding values. A changed PNG hash or performance delta is reported separately. Pixels and timings do not fail replay by themselves. Add explicit metric checks for budgets.
- `step_p50_us`, `step_p95_us` and `step_max_us` are wall-clock costs. For multi-section runs each is the maximum section statistic. `elapsed_us` sums step sections, excluding scene startup, separate queries and PNG writes. Counts and memory are maxima sampled at section ends. Draw calls and primitives are renderer counters from recently submitted frames. Headless values can be zero. Default adapter timings measure simulation cost. `render_each:true` adds a frame wait per adapter tick. These are diagnostic signals, not certified hardware benchmarks.

## Live operations

Use `plan` to execute a JSON array such as `scenarios/branch.json`. Always start with open. The live tools in [agent connections](agents.md) use the same names and parameters, with a handle instead of an implicit session. A plan can use a capture `name` ending in .png. It must be a new basename. `step` also supports `until` to stop on an exact state.outcome value. `events` retains the latest 10,000 events and returns the last 50 by default. Full experiment traces store all collected events.

The standard runtime entry point is `addons/forge_lab/runtime.gd`. It runs only as a custom SceneTree from the CLI. It does not add an RPC surface or debug input to exported games. Exclude development scripts and tests in production export presets as appropriate.
