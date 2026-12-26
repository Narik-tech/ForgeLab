"""Forge Lab command line. Python 3.10+, standard library only."""
from __future__ import annotations
import argparse
import json
import os
import sys
from pathlib import Path
from engine import ROOT, Project, Runtime, read_json, require
from experiments import experiment, matrix, plan_session
from project import asset, doctor, index, install, restore, worktree


def parse(text):
    if text == '-':
        return json.load(sys.stdin)
    if text.lstrip().startswith(('{','[')):
        return json.loads(text)
    return read_json(Path(text))


def cli():
    ap = argparse.ArgumentParser(description='Forge Lab • reproducible Godot scenarios and inspection')
    ap.add_argument('--path',default=str(ROOT),help='project containing addons/forge_lab')
    ap.add_argument('--godot',default=os.getenv('GODOT','godot'),help='path to Godot editor executable')
    ap.add_argument('--timeout',type=float,default=90,help='max seconds per engine request')
    ap.add_argument('--render',action='store_true',help='use the project renderer, requires a display')
    ap.add_argument('--pretty',action='store_true',help='indent JSON')
    sub = ap.add_subparsers(dest='cmd',required=True)
    for cmd,description in {'doctor':'probe Godot and the runtime protocol','import':'headless project import',
            'rpc':'local JSON-RPC over stdin/stdout','mcp':'serve MCP tools on stdin/stdout'}.items():
        parser = sub.add_parser(cmd,help=description)
        if cmd in ('mcp','rpc'):
            parser.add_argument('--allow-edit',action='store_true',help='allow hash-guarded scene commits')
    for cmd,description in {'run':'run an experiment and write trace + HTML','replay':'rerun a trace and detect divergence',
            'matrix':'evaluate a parameter grid','plan':'execute a list of runtime operations',
            'edit':'inspect or transactionally edit a saved scene'}.items():
        sub.add_parser(cmd,help=description).add_argument('data',help='JSON file, inline JSON or - for stdin')
    sub.add_parser('install',help='copy add-on and launcher to a project').add_argument('target')
    sub.add_parser('worktree',help='create isolated Git worktree off HEAD').add_argument('name')
    p = sub.add_parser('restore',help='restore a scene from an edit receipt')
    for key in ('scene','previous_sha256','sha256'):
        p.add_argument(key)
    p = sub.add_parser('index',help='find scripts, resources and dependency hints')
    p.add_argument('match',nargs='?',default='')
    p.add_argument('--limit',type=int,default=40)
    p = sub.add_parser('asset',help='inspect GLB with Blender')
    p.add_argument('file')
    p.add_argument('--process',action='store_true')
    p = sub.add_parser('clip',help='run scenario and render an MP4 with FFmpeg')
    p.add_argument('data')
    p.add_argument('--stride',type=int,default=2)
    p = sub.add_parser('inspect',help='inspect a running scene tree')
    p.add_argument('scene',nargs='?')
    p.add_argument('--node',default='.')
    p.add_argument('--depth',type=int,default=2)
    p.add_argument('--fields',nargs='*',default=[])
    args = ap.parse_args()
    return args


def execute(a):
    cmd = a.cmd
    if cmd=='install':
        return install(a.target)
    p = Project(a.path,a.godot,a.timeout,a.render)
    if cmd in ('mcp','rpc'):
        from server import serve
        return serve(p,cmd,a.allow_edit)
    if cmd=='doctor':
        return doctor(p)
    if cmd=='import':
        return p.batch('import')
    if cmd=='index':
        return index(p,a.match,a.limit)
    if cmd=='worktree':
        return worktree(p,a.name)
    if cmd=='restore':
        return restore(p,a.scene,a.previous_sha256,a.sha256)
    if cmd=='asset':
        return asset(p,a.file,a.process)
    if cmd=='inspect':
        with Runtime(p) as rt:
            opened = rt.call('open',**({'scene':a.scene} if a.scene else {}))
            return dict(opened,**rt.call('tree',path=a.node,depth=a.depth,fields=a.fields))
    spec = parse(a.data)
    if cmd=='run':
        return experiment(p,spec)
    if cmd=='matrix':
        return matrix(p,spec)
    if cmd=='replay':
        return experiment(p,spec['scenario'],spec)
    if cmd=='plan':
        return plan_session(p,spec)
    if cmd=='edit':
        return p.batch('edit',spec)
    if cmd=='clip':
        from report import clip_video
        return clip_video(p,spec,a.stride)
    raise ValueError(cmd)


def main():
    args = cli()
    try:
        result = execute(args)
        if result is None:
            return
        print(json.dumps(result,indent=2 if args.pretty else None,allow_nan=False))
        sys.exit(0 if result.get('ok') else 1)
    except Exception as e:
        print(json.dumps({'ok':False,'error':str(e),'type':type(e).__name__}))
        sys.exit(2)


if __name__=='__main__':
    main()
