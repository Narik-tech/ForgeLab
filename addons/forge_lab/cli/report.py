"""Portable trace viewer and optional FFmpeg clip export."""
import base64
import json
from pathlib import Path
import subprocess
import shutil
from engine import Runtime, read_json, require, local, write_json
from experiments import run, validate


def report(trace):
    data = read_json(trace)
    for shot in data['captures']:
        image = local(trace.parent,shot['path'])
        shot['src'] = 'data:image/png;base64,'+base64.b64encode(image.read_bytes()).decode('ascii')
    blob = json.dumps(data,ensure_ascii=True,allow_nan=False,separators=(',',':')).replace('<','\\u003c')
    template = Path(__file__).with_name('review.html').read_text(encoding='utf-8')
    trace.with_suffix('.html').write_text(template.replace('__TRACE__',blob),encoding='utf-8')


def clip_video(project,spec,stride):
    validate(spec)
    require(shutil.which('ffmpeg'),'ffmpeg is required on PATH')
    require(1<=stride<=spec['ticks'] and spec['ticks']//stride<=1800, 'Choose a stride yielding 1 to 1800 frames')
    frames = [{'tick':i} for i in range(stride,spec['ticks']+1,stride)]
    with Runtime(project,True) as rt:
        result = run(rt,dict(spec,captures=frames))
    write_json(project.out/'trace.json',result)
    dest = project.out/'clip.mp4'
    proc = subprocess.Popen(['ffmpeg','-v','error','-framerate',f"{result['physics_hz']}/{stride}",
           '-f','image2pipe','-vcodec','png','-i','-','-vf','pad=ceil(iw/2)*2:ceil(ih/2)*2',
           '-c:v','libx264','-pix_fmt','yuv420p','-threads','2','-movflags','+faststart',str(dest)],stdin=subprocess.PIPE)
    with proc:
        for shot in result['captures']:
            proc.stdin.write((project.out/shot['path']).read_bytes())
    require(not proc.returncode,'ffmpeg encoding failed')
    return dict(ok=result['ok'],file=str(dest),frames=len(frames),trace=str(project.out/'trace.json'))
