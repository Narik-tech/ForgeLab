# Editing authored scenes

Use this adapter to inspect and change saved scenes from a trusted Godot project. The editor plugin is optional. The CLI starts a disposable Godot process, loads the scene off-tree, and uses Godot's own scene serializer. The runtime commands are a separate view, useful for inspecting objects spawned by gameplay code.

## Review a camera change

From the unpacked project, save this request as `plan.json`.

```json
{
  "scene": "res://demo/arena.tscn",
  "scope": "Camera3D",
  "fields": ["fov", "position"],
  "ops": [
    {"op": "set", "path": "Camera3D", "property": "fov", "value": 52}
  ]
}
```

1. Run `python forge.py edit plan.json`. With the sample arena, the preview reports a field of view change from 45° to 52°. Confirm `ok`, review the `changes` and `diagnostics` arrays, and copy `sha256`.
2. Add two top-level members to the same request, `"commit": true` and `"expected_sha256": "…"`, using the digest returned by the preview.
3. Run the same command. Require both `ok` and `committed` to be true. Keep the response with the change for rollback. Check your Git diff and rerun a scenario that exercises this view.
4. To roll back, supply both hashes from the commit result in this order. Replace the placeholders before running.

```text
python forge.py restore res://demo/arena.tscn <previous_sha256> <sha256>
```

For another project use `python forge.py --path /my/project edit plan.json` after installing the add-on there. A single request targets one existing, project-local, non-symlinked `.tscn` file.

### Inspect without changes

Omit `ops` to read a scene. Set `schema` to discover property types, available signals and persisted connections on the scope node.

```json
{
  "scene": "res://demo/arena.tscn",
  "scope": "Boss",
  "depth": 1,
  "limit": 30,
  "schema": true,
  "fields": ["position", "collision_layer", "shape"]
}
```

All node paths are relative to the scene root, expressed as `.`. Scope limits the **report** only. A breadth-first scan defaults to four levels and 150 nodes. Limits are 64 levels, 1,000 nodes and 40 field names. `truncated` flags omitted children. Unknown fields are omitted per node. The schema lists stored properties, including resource types that the constrained writer cannot construct. Nodes inside an instance with `owned: false` must be changed in their source scene.

Diagnostics cover the inspected nodes. Warnings include missing meshes, collision shapes, singular transforms, unresolved relative NodePaths and animation track targets. A scene may intentionally build these at runtime. Inspect those cases in the running game. A warning can coexist with `ok: true`. Engine errors stop a commit.

## Compose a test fixture

A request can apply up to 256 operations in order. This example creates a gate with matching render and collision geometry in the demo. It is a scene fixture for camera and spatial queries. The demo's scripted combat model does not automatically use added geometry.

```json
{
  "scene": "res://demo/arena.tscn",
  "scope": "Gate",
  "ops": [
    {"op":"add", "name":"Gate", "type":"StaticBody3D"},
    {"op":"set", "path":"Gate", "property":"position", "value":[4,1,0]},
    {"op":"add", "name":"Visual", "type":"MeshInstance3D", "parent":"Gate"},
    {"op":"set", "path":"Gate/Visual", "property":"mesh", "value":{"type":"BoxMesh","props":{"size":[0.5,2,4]}}},
    {"op":"add", "name":"Collider", "type":"CollisionShape3D", "parent":"Gate"},
    {"op":"set", "path":"Gate/Collider", "property":"shape", "value":{"type":"BoxShape3D","props":{"size":[0.5,2,4]}}}
  ]
}
```

| Operation | Required members | Behavior |
| --- | --- | --- |
| `set` | `path`, `property`, `value` | Set a supported stored field or transform component. |
| `add` | `name`, `type` | Create an allowed built-in node under optional `parent`, defaulting to the root. |
| `instance` | `name`, `scene` | Instantiate an existing project-local scene under optional `parent`. Keep the source link. |
| `connect` | `path`, `signal`, `target`, `method` | Persist a signal connection to an existing method. Verify callback arguments in gameplay tests. |

For example, a project with a torch scene and a timer callback could use these operations.

```json
[
  {"op":"instance","parent":"Gate","scene":"res://props/torch.tscn","name":"Torch"},
  {"op":"connect","path":"Cooldown","signal":"timeout","target":".","method":"_on_cooldown"}
]
```

Use JSON booleans, numbers and strings for matching scalar properties. Vectors use two or three numbers. Colors use four RGBA components. StringName and NodePath use strings. The primitive resource syntax creates a new embedded resource with optional scalar, vector or color properties. `NODE_TYPES` and `RESOURCE_TYPES` in `addons/forge_lab/editor/scene_ops.gd` enumerate accepted types. The writer excludes script attachment, arbitrary calls, owner changes, node renaming and deletion. Complex refactors and dependency repair still require the editor. Validation failures identify the zero-based `op_index` when available.

## Review in the editor

Enable **Project → Project Settings → Plugins → Forge Lab**. Open a scene and select **Forge Lab** at the bottom.

- **Inspect selection** reads the selected subtree and shows diagnostics. Without a selection, it inspects the current scene.
- Paste a request containing only `set` operations and choose **Preview**. This uses the editor's current values, including unsaved changes. The preview shows requested values before setters or constraints run. Avoid changing the same property twice.
- **Apply with undo** rechecks the target nodes and previous values and groups the edit into one normal undo action. Save the scene separately when satisfied. Use **Copy result** to send the JSON to an agent.

The panel is an explicit local review surface. It does not start a listener. Structural operations use the headless workflow.

## Persistence and limits

- Close scenes with unsaved work before CLI commits. The CLI only observes saved files. Isolate simultaneous writers in separate worktrees.
- A commit checks the original hash, acquires a per-scene lock, packs and reloads a sibling staging file, verifies node structure and changed properties, backs up the exact original under `.godot/forge_lab/backups`, checks the hash again and renames the staged file over the original. The lock coordinates Forge Lab writers. An external editor can still race the final rename. After a crash, check for active writers before removing a stale lock identified by the error response.
- Existing scene UIDs are retained. Godot may normalize formatting, regenerate resource IDs, insert missing node IDs or discard comments. A preview describes semantic edits and does not show serializer formatting. Keep project history in version control. Clearing the Godot cache can remove local backups.
- A preview does not invoke the scene's normal gameplay loop. Loading a project can still execute existing initializers, setters, native extensions and tool scripts. Only open trusted projects. The request format does not accept GDScript snippets.
- Run `python tests/test_edit.py -v` to exercise the adapter in isolated projects. Set `GODOT` to the editor executable if it is not on PATH. Re-run these tests and inspect a representative scene diff before adopting a future engine version.
