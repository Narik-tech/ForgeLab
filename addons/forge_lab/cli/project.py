"""File, process and project tools. All relative paths are project-local."""
from __future__ import annotations
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
from collections import defaultdict
from pathlib import Path
from engine import ADDON, ROOT, VERSION, Runtime, fingerprint, local, read_json, require, safe_name, write_json


def doctor(project):
    version = subprocess.check_output([project.godot,'--version'],timeout=10,text=True).strip()
    with Runtime(project) as rt:
        return dict(ok=True,tool=VERSION,python=sys.version.split()[0],godot=version,
                    nested_user_dir=Path(rt.hello['user_dir']).is_relative_to(rt.dir),
                    protocol=rt.hello['protocol'],physics_hz=rt.hello['physics_hz'],
                    baseline=version.startswith('4.8.'),project=str(project.path),
                    blender=shutil.which('blender'),ffmpeg=shutil.which('ffmpeg'))


def install(dest):
    path = Path(dest).resolve(strict=True)
    require((path/'project.godot').is_file(),'Target must contain project.godot')
    target = local(path,ADDON)
    require(not target.exists() and not (path/'forge.py').exists(),'Existing installation or launcher. Review and update in Git.')
    shutil.copytree(ROOT/ADDON,target,ignore=shutil.ignore_patterns('__pycache__','*.pyc'))
    shutil.copy2(ROOT/'forge.py',path/'forge.py')
    return dict(ok=True,path=str(target),next='Run python forge.py import from that project. The editor plugin is optional.')


def restore(project,scene,previous,current):
    require(re.fullmatch(r'res://[\w ./-]+\.tscn',scene) and '..' not in scene, 'Expected local res:// scene')
    require(all(re.fullmatch('[0-9a-f]{64}',s) for s in [previous,current]),'Expected two SHA256 strings')
    source = local(project.path,scene[6:])
    folder = local(project.path,'.godot/forge_lab')
    backup = local(folder,'backups/'+previous+'.tscn')
    lock = folder/(hashlib.sha256(scene.encode()).hexdigest()+'.lock')
    lock.mkdir()
    temp = None
    try:
        require(fingerprint(backup)==previous,'Backup hash mismatch')
        require(fingerprint(source)==current,'Scene changed since commit')
        with tempfile.NamedTemporaryFile(dir=source.parent,delete=False) as f:
            temp = Path(f.name)
            f.write(backup.read_bytes())
        shutil.copymode(source,temp)
        require(fingerprint(temp)==previous and fingerprint(source)==current,'Scene or backup changed during restore')
        temp.replace(source)
    finally:
        if temp:
            temp.unlink(missing_ok=True)
        lock.rmdir()
    return dict(ok=True,scene=scene,sha256=fingerprint(source))


def index(project,match='',limit=40):
    """Small static hints. Runtime queries resolve dynamic objects and inherited data."""
    files, users = {},defaultdict(list)
    for here,dirs,names in os.walk(project.path):
        dirs[:] = sorted(d for d in dirs if not d.startswith('.') and d not in ('__pycache__','node_modules'))
        if '.gdignore' in names:
            dirs.clear()
            continue
        for n in sorted(names):
            path = Path(here)/n
            if path.is_symlink() or path.suffix not in {'.gd','.cs','.tscn','.tres','.gdshader','.glb','.gltf','.scn','.res'}:
                continue
            key = 'res://'+path.relative_to(project.path).as_posix()
            record = {'path':key,'bytes':path.stat().st_size}
            if path.suffix in {'.gd','.tscn','.tres','.cs','.gdshader'} and record['bytes']<2_000_000:
                s = path.read_text(encoding='utf8',errors='replace')
                refs = sorted(set(re.findall(r"""['"](res://[^'"\n]+)['"]""",s)))
                for ref in refs:
                    users[ref].append(key)
                if refs:
                    record['references'] = refs[:50]
                if path.suffix=='.gd':
                    record['symbols'] = re.findall(r'(?m)^(?:static )?(?:class_name|signal|func) (\w+)',s)[:75]
                if path.suffix=='.tscn':
                    record['nodes'] = len(re.findall(r'(?m)^\[node ',s))
            files[key] = record
    for key in files:
        if key in users:
            files[key]['used_by'] = users[key][:50]
    config = project.config.read_text(encoding='utf8')
    matches = [v for k,v in sorted(files.items()) if match.lower() in (k+' '+' '.join(v.get('symbols',[]))).lower()]
    return dict(ok=True,total=len(files),matches=len(matches),files=matches[:max(1,min(250,limit))],
        main=re.findall(r'(?m)^run/main_scene="([^"]+)"',config),
        input_actions=re.findall(r'(?m)^([\w.-]+)=\{\s*"deadzone"',config),
        missing_hints=[s for s in users if Path(s).suffix and '..' not in s and not (project.path/s[6:]).exists()][:50])


def worktree(project, name):
    require(re.fullmatch(r'[a-zA-Z0-9][\w-]{0,45}',name),'Use a short alphanumeric worktree name')
    def git(*args):
        result = subprocess.run(['git','-C',str(project.path),*args],capture_output=True,text=True,timeout=90)
        require(result.returncode==0, result.stderr.strip())
        return result.stdout.strip()
    top = Path(git('rev-parse','--show-toplevel')).resolve()
    path = top.with_name(top.name+'-forge-'+name)
    require(not path.exists(),'Destination exists')
    require(not git('status','--porcelain','--untracked-files=normal'), 'Commit or stash changes before branching. Worktrees use HEAD.')
    branch = 'forge/'+name
    git('worktree','add','-b',branch,str(path),'HEAD')
    return dict(ok=True,path=str(path/project.path.relative_to(top)),branch=branch,head=git('rev-parse','HEAD'))


def asset(project, file, process):
    source = Path(file).resolve(strict=True)
    require(source.suffix.lower()=='.glb','Use a .glb asset')
    output = project.out/'asset.json'
    args = [os.environ.get('BLENDER','blender'),'-b','--factory-startup','--disable-autoexec','-t','2',
            '--python-exit-code','1','--python',str(Path(__file__).with_name('blender_asset.py')),
            '--',str(source),str(output)]
    if process:
        args.append(str(project.out/'processed.glb'))
    result = subprocess.run(args,capture_output=True,text=True,errors='replace',timeout=project.timeout)
    log = project.out/'blender.log'
    log.write_text(result.stdout+result.stderr,encoding='utf8')
    require(not result.returncode and output.exists(),f'Blender failed. See {log}')
    return dict({'ok':True},**read_json(output),report=str(output))
