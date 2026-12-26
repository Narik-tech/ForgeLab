# The Cinder Warden

This arena exercises the Forge Lab adapter with a short, reproducible third-person duel. All models, stage geometry, lighting and motion are generated with built-in Godot types. No external assets are needed.

## Play a round and reproduce it

1. Open the included project, run it with F5 and press a movement or combat key. Until your first input the encounter waits at tick zero.
2. Keep the Warden within reach. Try a sidestep during a thrust, a stationary dodge against a sweep, then a counterattack. The blue diamond marks invulnerability.
3. Press **P** to overwrite `user://forge_round.json` with your current round. Godot prints its absolute path in Output. You can save after the fight ends. **R** resets the current round.
4. Give the saved file to the same scenario runner used for automated tests. It contains one-based action segments, the seed, scene and tick count. Add checks or change an input tick to branch the result.

| Key | Automation action | Effect |
| --- | --- | --- |
| W, A, S, D | `forward`, `left`, `back`, `right` | Approach, circle, retreat or circle in reverse. Directions are relative to lock-on. |
| Space | `dodge` | Pay 24 stamina to roll. Hold a direction to travel up to 2.4 m. |
| J or left mouse | `attack` | Pay 16 stamina to strike for 24 damage at an offset of 12 ticks. Reach is 3.48 m. |
| K or right mouse | `block` | Prevent a hit by spending its damage in stamina. Insufficient stamina allows the full hit. |

Held actions repeat when eligible. Simultaneous inputs prioritize dodge, then attack, then block. The model runs at 60 ticks per second in the included project. The scripts in `demo/` are optional when installing the add-on elsewhere.

## Reproduce a timing boundary

With default settings the first sweep checks contact on ticks 40 through 45. First contact consumes the attack even if it was blocked or evaded. Standing still therefore takes damage on tick 40 only.

A dodge accepted on tick D gives invulnerability from D + 3 through D + 17 inclusive. At the default positions a stationary dodge on any tick from **23 through 37** avoids the first sweep. Tick 22 ends one tick too early. Tick 38 starts one tick too late. A second roll is eligible after 29 ticks. Strikes lock actions for 32 ticks and incoming damage interrupts them.

| Scenario option | Default | Meaning |
| --- | --- | --- |
| `seed` | 1 | Separate deterministic integer sequences drive boss selection and bot input. |
| `attack` | omitted | Opens with sweep, then selects seeded moves. Set one move name below to repeat it. |
| `distance` | 3.2 | Initial separation in meters, clamped to 1.1–18. |
| `player_hp`, `boss_hp` | 100, 300 | Initial maximum and current health, each at least one. |
| `stamina` | 100 | Initial stamina from 0 through 100. |
| `bot` | `manual` | Player policy. In automation, manual waits for scheduled inputs while the boss continues. |

| Move | First active tick | Active ticks | Cycle | Reach (m) | Half angle | Damage |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `sweep` | 40 | 6 | 108 | 3.8 | 95° | 25 |
| `slam` | 63 | 8 | 139 | 4.0 | 31° | 42 |
| `thrust` | 28 | 5 | 83 | 4.7 | 16° | 20 |
| `cleave` | 50 | 7 | 116 | 3.6 | 54° | 31 |
| `spin` | 45 | 12 | 117 | 4.0 | 180° | 25 |
| `lunge` | 34 | 5 | 101 | 4.9 | 26° | 32 |

The Warden tracks the player until the last part of windup. Some attacks advance during the last seven windup ticks. At half boss health, phase two shortens **subsequent** windups by five ticks and cycles by fourteen.

## Automated policies

- `beginner`, `intermediate` and `expert` approach and punish openings. The first two add seeded timing errors to reaction ticks. The expert knows the attack timeline.
- `aggressive` advances and strikes continuously. `defensive` guards before impact and counters in recovery.
- `explorer` circles and retreats. `exploit` circles while pressing forward and attacking. `chaos` picks a random action each tick.

Scheduled input fields override the same action in a bot's decisions. Use manual mode for precise, isolated timing experiments. These are scripted test policies. Their success rates describe this simulation only.

## What to inspect

Use `player_hp`, `boss_hp`, `stamina`, `invulnerable`, `player_state`, `boss_state`, `attack`, `phase`, `attack_tick`, `active_at`, `active_until`, `distance`, `player_position`, `boss_position` and `outcome` in checks. A terminal state freezes the model's `tick` at victory or defeat. The outer runner may continue until its requested horizon.

A `damage` event records target, amount and resulting health. Compare it with `windup`, `active`, `recovery`, `attack`, `dodge`, `iframes`, `evade`, `block`, `miss`, `phase` and `outcome`. The complete branch snapshot includes action timers, attack commitment, position, roll vector and both random streams.

The scene provides `Player` and `Boss` capsule bodies on collision masks 2 and 4, a `Floor` cylinder on mask 1, a `Walkable` navigation polygon and a current `Camera3D`. Query a path from Player to Boss or cast a ray at chest height. Decorations are visual. Combat uses explicit distance and angle tests. Mesh contact, rigid body simulation and navigation queries do not decide damage. The stage uses a synchronous navigation map while loaded, restoring its prior setting on exit.

Rendered runs add procedural mesh hierarchies and a HUD. Headless runs skip them, keeping the model, camera, collision shapes and navigation. The animated figures use articulated Node3D transforms, so skeletal animation queries are intended for your own rigged characters. The dynamic meshes appear when running the scene, not while editing the static scene file.

The two capsule colliders are StaticBody3D proxies whose positions are assigned by the adapter. This makes ray and overlap observations follow the analytical model while the physics solver is paused. Keep real character controllers in native mode when they need integration by the physics server.
