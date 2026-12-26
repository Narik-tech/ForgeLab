# Agent connections

## Shell

From a directory with `forge.py`, use `python forge.py --help`. Start with this prompt in the agent of your choice.

> Reproduce the first boss hit using control.json. Find the earliest and latest dodge ticks with window.json and rerun the two adjacent failures as single cases. Compare the damage and evade events. Use the visual scenario to inspect contact at tick 40. Report evidence and keep the combat rules unchanged.

The included AGENTS.md is for the demo checkout. The installer deliberately leaves existing agent instructions alone. Copy relevant workflow steps into your project's own instructions if you want agents to use the tooling automatically.

## MCP over stdio

Set the command to an absolute Python executable and pass the launcher path as the first argument. Substitute real paths. Here is a typical JSON client entry.

```json
{
  "mcpServers": {
    "forge_lab": {
      "command": "/absolute/path/to/python3",
      "args": ["/absolute/path/to/game/forge.py", "--godot", "/absolute/path/to/godot", "mcp"]
    }
  }
}
```

Equivalent TOML entry for a client using an `mcp_servers` table.

```toml
[mcp_servers.forge_lab]
command = "/absolute/path/to/python3"
args = ["/absolute/path/to/game/forge.py", "--godot", "/absolute/path/to/godot", "mcp"]
```

On Windows use forward slashes or escaped backslashes in client strings. Use the console-enabled editor binary when available. Keep standard output reserved for the protocol.

The service supports stdio tool discovery and calls, including the legacy initialize handshake and modern server/discover. It handles one request at a time, up to four live children. A long matrix can block other calls. Launch independent CLI jobs or separate services for parallel work. The service supplies tools only. No remote listener, shell command tool or arbitrary script evaluation is exposed. The Godot project itself must be trusted.

| Tool | Typical arguments |
|---|---|
| index | `{"match":"arena","limit":10}` |
| open | `{"scene":"res://demo/arena.tscn","render":true,"options":{"seed":1}}` |
| tree | `{"handle":"…","path":"Player","depth":1,"fields":["position"]}` |
| state | `{"handle":"…"}` |
| step | `{"handle":"…","ticks":40,"inputs":[{"tick":30,"action":"dodge"}]}` |
| query | `{"handle":"…","kind":"camera","target":"Boss"}` |
| capture | `{"handle":"…","pass":"collision","inline":true}` |
| events | `{"handle":"…","kind":"damage","since":20}` |
| save, load | `{"handle":"…","name":"windup"}` |
| close | `{"handle":"…"}` |
| run | A scenario object, for example `{"ticks":60,"checks":[{"field":"player_hp","eq":75}]}` |
| matrix | A matrix object with base and vary |
| edit | `{"scene":"res://demo/arena.tscn","scope":"Boss","schema":true}` |

Use the handle returned by open. An idle child exits after 15 minutes. Each capture returns a file path. MCP also supplies a PNG for images up to 4 MB unless `inline` is false. Large text results are written locally and replaced with a shorter response containing the path. Scene commits are disabled over MCP and RPC unless the server starts with `mcp --allow-edit` or `rpc --allow-edit`. That flag still requires the preview hash. Tests and previews can create artifacts and run existing project code.

## Direct JSON-RPC

Start `python forge.py rpc`. Send one UTF-8 JSON object per line, using tool names directly as methods. Use the same process for all calls on a handle. These examples show the first two requests.

```jsonl
{"jsonrpc":"2.0","id":1,"method":"describe","params":{}}
{"jsonrpc":"2.0","id":2,"method":"open","params":{"scene":"res://demo/arena.tscn"}}
```

Use the returned `result.handle` in `params` of the subsequent calls. Raw RPC returns JSON metadata for captures. For a single script without a live interaction, `plan` takes an array of operation objects and manages the handle internally.

## Parallel work

Use `python forge.py worktree combat` from a clean Git checkout. It creates a local branch named `forge/combat` and a sibling working tree. Run import within that tree. Assign each writer its own worktree. Avoid simultaneous imports or multiple editors writing one scene. Review each branch with your normal Git tools.

Each runtime child receives a temporary mailbox and redirected application-data environment variables. Check `doctor` for `nested_user_dir` on the target machine. The runtime deletes this temporary data when it closes. This is best-effort separation. Editor import, native libraries, custom storage paths, Steam and external services can use other locations. Use test configurations for anything with external side effects.
