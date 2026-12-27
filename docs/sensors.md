# Observe a 3D scene

Use these JSON objects as runtime requests after opening a scene. Keep one scene loaded and paused when comparing passes. All paths are relative to that scene, positions are world coordinates and durations are seconds unless stated otherwise.

Example plan for the included scene. Save it as `view.json` and run `python forge.py plan view.json`. The presence of a capture opens a rendered session automatically.

```json
[
  {"op":"open","options":{"attack":"sweep"}},
  {"op":"step","ticks":40},
  {"op":"query","kind":"camera","target":"Boss","height":1.6},
  {"op":"capture","pass":"color","name":"impact.png"},
  {"op":"capture","pass":"collision","name":"bodies.png"}
]
```

## Find the cause of a blocked view

```json
{"op":"query","kind":"camera","target":"Boss","height":1.6}
```

If `in_frustum` is false, inspect camera framing first. If `blocked` is true, `hit` identifies the first physics collider, hit point, normal and distance. Compare a second query with `mask: 1` to isolate arena geometry in the demo. Characters use layers 2 and 3, which have mask values 2 and 4. Collision and visible geometry can differ. Inspect the matching rendered view to catch transparent objects, camera clipping or visible objects without physics bodies.

## Query an open session

Each row shows additional fields for `op: "query"`. Supply `kind` with the name in the first column.

| Kind | Example fields | Result |
|---|---|---|
| ray | `{"from":"Player","to":"Boss","height":1.2}` | First obstruction between endpoints and exact distance |
| camera | `{"target":[0,1.2,0]}` | Frustum, screen position in viewport pixels and ray from active camera |
| overlap | `{"at":"Player","height":1,"radius":1.5,"limit":16}` | Sphere intersection, one entry per collider shape, including the origin body |
| path | `{"from":"Player","to":"Boss","layers":1,"tolerance":0.5}` | Route, full length, start and end gaps, reachability |
| bounds | `{"node":"Boss","detail":true}` | Combined world AABB of visible geometry. Falls back to enabled collision shapes when visual geometry is absent, as in the headless demo. Empty meshes are skipped. `unmeasured` lists MultiMesh nodes the headless renderer cannot measure, unless they have a `custom_aabb` |
| animation | `{"node":"Player","clip":"roll"}` | AnimationPlayer or AnimationTree activity, available clips, root motion translation, top-level and nested state machines, optional per-clip track destinations and key counts |
| skeleton | `{"node":"Player","offset":0,"limit":24}` | Bones by rig and index, parent indices, world positions and rotations |

Points accept an explicit `[x,y,z]` or a Node3D path. Height is added only to node positions along world Y. Its default is 1 for rays, cameras and orbit targets, and 0 for overlap and path. Use `from_height` and `to_height` for asymmetric rays. Ray and camera checks automatically ignore physics objects under named endpoints, and the moving body or area an endpoint is part of. A static body above an endpoint still blocks. Use explicit coordinates to include those bodies. Set an integer collision `mask` or `areas` boolean to filter. Area3D is included by default only for overlaps.

The path query needs a synchronized navigation region in the default World3D. It accepts only a route whose two endpoints lie within tolerance. The arena uses direct movement and provides a floor navigation polygon for probes. An empty result from animation or skeleton is valid for procedural characters, including this demo. Track validation checks only that the destination node resolves. Bounds use mesh AABBs, which may include unused space around animated geometry.

Limits default to 64 and cap at 512. Use `offset` for bones and clip tracks. A truncated path still reports the full route length.

## Capture a frame

Request a rendered session before opening the scene. The dummy display driver cannot produce a screenshot.

```json
{"op":"capture","pass":"color","name":"impact.png"}
```

```json
{"op":"capture","pass":"collision","name":"from-right.png","orbit":{"target":"Boss","height":1.5,"distance":6,"yaw":90,"pitch":16}}
```

The default color capture includes the HUD. An orbit or diagnostic view uses a temporary 3D viewport without the 2D HUD. Yaw starts on +Z toward +X, positive pitch looks down, and angles are degrees. Set `pitch: 89` for a near overhead view.

| Pass | Interpretation |
|---|---|
| color | Normal scene rendering |
| collision | Enabled CollisionShape3D wireframes. Cyan indicates bodies and pink indicates areas |
| skeleton | Amber segments connect each bone to its parent |
| navigation | Amber contours mark polygons in enabled NavigationRegion3D nodes |
| depth | White near the camera, black at the specified `range` in world units and beyond, default 25. Display gamma varies by renderer |
| ids | Color-coded GeometryInstance3D nodes with companion JSON mapping lowercase RGB hex to relative scene path. Black is background |
| unshaded | Viewport debug view without lighting |
| overdraw | Viewport debug view of overlapping fragment work where supported by the renderer |

The ID and depth views temporarily replace materials inside the disposable run and pause the tree while they do. These views approximate opaque geometry. They ignore material-specific displacement, cutouts and transparency. ID colors are quantized to 48 levels per channel for 110,592 possible codes. Exclude edge pixels and check the palette when changing renderer. The active scene camera and original materials remain in place after capture. The debugger does not freeze independent GPU effects or nodes with an always-on process mode. Collect screenshots serially.

## Verify after upgrading Godot

Run `godot --headless --script tests/test_sensors.gd`, then `godot --audio-driver Dummy --script tests/test_sensors.gd` on a desktop with graphics. The second test checks all passes and validates a pixel against its ID legend. The synthetic scene includes a navigation region, an obstruction, a skeleton and a dangling animation track.
