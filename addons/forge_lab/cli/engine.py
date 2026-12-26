"""Godot subprocess boundary. A private directory per child, no network listener."""
from __future__ import annotations
import json
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

VERSION = '1.0.0'
ROOT = Path(__file__).resolve().parents[3]
ADDON = Path('addons/forge_lab')
SCRIPT = 'res://addons/forge_lab/'
OPS = ('open','tree','state','step','query','capture','events','save','load')


def require(ok, msg):
    if not ok:
        raise ValueError(msg)


def write_json(path: Path, obj):
    path.write_text(json.dumps(obj, ensure_ascii=False, allow_nan=False, indent=2)+'\n', encoding='utf-8')


def read_json(path: Path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def fingerprint(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def local(root, rel):
    path = (root / rel).resolve()
    require(path.is_relative_to(root.resolve()), 'Path leaves its allowed directory')
    return path


def safe_name(label):
    require(isinstance(label, str) and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,95}',label),
            'Use a short file name with letters, digits, underscores, dots or dashes.')
    return label


def errors(log):
    # Do not turn a GDScript exception into a green CI test just because Godot exited zero.
    return [line for line in log.splitlines() if re.search(r'(^|\s)(SCRIPT ERROR|ERROR|FATAL):',line)]


def check_timeline(items, start, ticks):
    require(type(ticks) is int and 1 <= ticks <= 100000, 'ticks must be an integer in 1..100000')
    require(isinstance(items,list), 'inputs must be an array')
    previous = {}
    for i in items:
        require(isinstance(i,dict) and type(i.get('tick')) is int and type(i.get('duration',1)) is int,
                'Each input requires an integer tick and optional integer duration')
    for i in sorted(items, key=lambda v:v['tick']):
        a, t, length, strength = i.get('action'), i['tick'], i.get('duration',1), i.get('strength',1)
        require(isinstance(a,str) and a and set(i) <= {'action','tick','duration','strength'}, 'Bad input fields')
        require(start < t and length >= 1 and t+length-1 <= start+ticks, f'{a} must fit ticks {start+1}..{start+ticks}')
        require(type(strength) in (int,float) and 0 < strength <= 1, 'strength must be in (0,1]')
        require(previous.get(a,0) < t, f'Overlapping holds for {a}')
        previous[a] = t+length-1


class Project:
    def __init__(self, path, godot='godot', timeout=90, render=False):
        self.path = Path(path).resolve()
        self.config = self.path / 'project.godot'
        require(self.config.is_file(), f'Cannot find {self.config}')
        self.godot = shutil.which(godot) or godot
        self.timeout = timeout
        self.render = render
        self.base = local(self.path,'.forge')
        self.base.mkdir(exist_ok=True)
        local(self.base,'.gdignore').touch()
        ignore = local(self.base,'.gitignore')
        if not ignore.exists():
            ignore.write_text('*\n',encoding='utf8')
        self.out = Path(tempfile.mkdtemp(prefix=time.strftime('%Y%m%d-%H%M%S-'),dir=self.base))
        self.hz = 60
        rate = re.search(r'(?m)^common/physics_ticks_per_second\s*=\s*(\d+)',self.config.read_text(encoding='utf8'))
        if rate:
            self.hz = int(rate[1])

    def command(self, render=False):
        return [self.godot, '--path', str(self.path)] + (
            ['--audio-driver','Dummy','--disable-vsync'] if render else ['--headless'])

    def batch(self, operation, data=None):
        folder = Path(tempfile.mkdtemp(dir=self.out,prefix='job-'))
        args = self.command()
        if operation == 'import':
            args += ['--import']
        else:
            write_json(folder/'in.json',data)
            args += ['--script',SCRIPT+'editor/batch.gd','--',str(folder/'in.json'),str(folder/'out.json')]
        result = subprocess.run(args, capture_output=True, text=True, errors='replace', timeout=self.timeout)
        log = result.stdout + result.stderr
        (folder/'godot.log').write_text(log,encoding='utf8')
        if operation == 'edit' and (folder/'out.json').is_file():
            out = read_json(folder/'out.json')
            if not out.get('ok'):
                return out
        else:
            out = {'ok':operation=='import','log':str(folder/'godot.log')}
        if result.returncode or errors(log) or not out['ok']:
            out.update(ok=False,error=log[-3000:] or 'Godot task failed without output.')
        return out


class Runtime:
    def __init__(self, project, render=None):
        self.project = project
        self.render = project.render if render is None else render
        self.process = None
        self.tick = 0
        self.at = 0

    def __enter__(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='forge-')
        self.dir = Path(self.tmp.name)
        self.log = self.project.out / (self.dir.name+'.log')
        (self.dir/'session').touch()
        # Separate user:// data between agents and from normal saves on Linux/Windows.
        env = os.environ.copy()
        for key in ('XDG_DATA_HOME','XDG_CONFIG_HOME','XDG_CACHE_HOME','APPDATA','LOCALAPPDATA'):
            env[key] = str(self.dir/key)
        if os.sys.platform == 'darwin':
            env['HOME'] = str(self.dir)
        args = self.project.command(self.render) + ['--fixed-fps',str(self.project.hz),
                '--script',SCRIPT+'runtime.gd','--',str(self.dir)]
        try:
            with self.log.open('wb') as dest:
                self.process = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=dest, stderr=subprocess.STDOUT, env=env)
            self.hello = self.receive()
            require(self.hello.get('protocol')==1, 'Incompatible automation protocol')
            return self
        except BaseException:
            self.close()
            raise

    def receive(self):
        deadline = time.monotonic()+self.project.timeout
        reply = self.dir/'reply'
        while not reply.exists():
            if self.process.poll() is not None or time.monotonic()>deadline:
                reason = f'Godot exited ({self.process.returncode})' if self.process.poll() is not None else 'Godot timed out'
                raise RuntimeError(f'{reason}. See {self.log}\n'+self.log.read_text(errors='replace')[-2400:])
            time.sleep(.003)
        data = read_json(reply)
        reply.unlink()
        with self.log.open('rb') as f:
            f.seek(self.at)
            log = f.read().decode('utf8','replace')
            self.at = f.tell()
        if errors(log):
            raise RuntimeError(f'Engine diagnostics in {self.log}\n'+log[-2400:])
        require(data.get('ok'), data.get('error',str(data)))
        return data

    def call(self, op, **kwargs):
        require(op in OPS or op=='close', 'Unsupported runtime operation')
        if op=='step':
            check_timeline(kwargs.get('inputs',[]),self.tick,kwargs.get('ticks',1))
            require(not kwargs.get('render_each') or self.render, 'render_each requires rendering')
            rate = kwargs.get('sample',0)
            require(type(rate) is int and rate>=0, 'sample must be a nonnegative integer')
        if op=='open':
            require(isinstance(kwargs.get('options',{}),dict), 'options must be an object')
        if op=='capture':
            name = safe_name(kwargs.pop('name',f'frame-{self.tick}-{time.time_ns()}.png'))
            require(name.endswith('.png'),'Capture names must end in .png')
            target = local(self.project.out,name)
            require(not target.exists(), 'Capture file already exists. Choose another name.')
        write_json(self.dir/'tmp',dict(kwargs,op=op))
        (self.dir/'tmp').replace(self.dir/'request')
        result = self.receive()
        if op in ('open','load','step'):
            self.tick = result['tick']
        if op=='capture':
            shutil.copyfile(self.dir/'frame.png',target)
            if result.get("legend") == "frame.ids.json":
                legend = target.with_suffix(".ids.json")
                shutil.copyfile(self.dir/"frame.ids.json",legend)
                result["legend"] = str(legend)
            result['path'] = str(target)
            result['sha256'] = fingerprint(target)
        return result

    def close(self):
        if self.process is not None and self.process.poll() is None:
            (self.dir/'session').unlink(missing_ok=True)
            try:
                self.process.wait(timeout=1.5)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        self.tmp.cleanup()

    def __exit__(self,*_):
        self.close()
