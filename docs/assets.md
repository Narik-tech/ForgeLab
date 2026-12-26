# Blender asset checks

Use the asset command on a trusted, self-contained GLB 2.0 file. Set `BLENDER` to the executable path if Blender is outside your system path. The integration uses Blender's bundled Python and glTF importer. It was tested with Blender 4.3.2 and Godot 4.8 on Linux.

```sh
python forge.py asset prop.glb
python forge.py asset prop.glb --process
```

## Read the audit

The JSON report lists source triangles across mesh objects, vertex counts, Blender XYZ dimensions, material slots, texture sizes, UV layers, shape key counts, armature bone counts and roots, animation channels and Blender action frame ranges. The triangle total counts each instance. The animation ranges use Blender's import timebase. Avoid treating them as physics ticks.

Inspect `warnings` before processing. The audit checks mirrored transforms, zero-area triangles, vertices disconnected from faces, nonmanifold edges and unweighted rig vertices. It runs a temporary weld at 0.000001 Blender units before checking edge topology to avoid counting seams as holes. An open cloth mesh can legitimately have boundary edges. Unweighted checks test vertex groups, so verify deform bone bindings separately. A successful audit reports `ok: true` even if there are warnings.

## Prepare static props

The processing option writes a new `processed.glb` alongside the report in the run directory. The original stays unchanged. Only static meshes are eligible. The tool rejects animations, skins and shape keys in this mode.

- Blender generates a Smart UV Project layout only for meshes with no UV layer.
- Each suitable mesh gets a child convex hull with Godot's `-convcolonly` suffix. The 4.8 importer turns that helper into a static collider. Degenerate shapes can have `collision: null`. Objects already named as collision helpers are skipped.
- The `changes` array describes the generated additions. Top-level diagnostics refer to the original input.

Use the original GLB as the input for each new trial. Inspect the new copy and move it into an imported project directory only after review. A convex hull can fill gaps in doorways, arches and hollow props. Prefer a set of authored shapes for such objects. Review scale, normals, unusual material extensions and UV seams after any glTF round trip. Use the collision pass and ray queries to check that an intended doorway is clear.

## Run independently

The CLI runs Blender in background mode with factory settings and automatic Python execution disabled. For troubleshooting you can invoke the worker directly. Use fresh, absolute paths for the report and output. Omit the last path for a read-only audit.

```sh
blender -b --factory-startup --disable-autoexec -t 2 --python-exit-code 1 \
  --python addons/forge_lab/cli/blender_asset.py -- \
  /absolute/prop.glb /absolute/result.json /absolute/processed.glb
```

Check the process exit code and the report's `ok` flag. Invalid or unsupported inputs produce `ok: false` with a reason. Blender may report that optional Draco compression is unavailable. This worker does not request compression.

Run `python tests/test_assets.py` to generate a static cube without UVs and an animated cube in a temporary folder. The test inspects the animation, verifies the source stays unchanged, imports the processed result into a new Godot project, and checks for UVs, one visible mesh and a convex collision shape.
