"""Version 1 experiment schema. No game-specific commands in the runner."""
from __future__ import annotations
import copy
import itertools
import operator
from collections import Counter, defaultdict
from pathlib import Path
from engine import Runtime, check_timeline, require, write_json


def lookup(obj, key):
    for part in key.split('.'):
        if isinstance(obj,list):
            obj = obj[int(part)]
        else:
            require(isinstance(obj,dict) and part in obj, f'Field {key} is missing at {part}')
            obj = obj[part]
    return obj


def replace(obj, key, value):
    path = key.split('.')
    target = lookup(obj,'.'.join(path[:-1])) if len(path)>1 else obj
    final = int(path[-1]) if isinstance(target,list) else path[-1]
    require(isinstance(target,list) or final in target, f'No such parameter {key}')
    target[final] = value


OPS = {'eq':operator.eq,'ne':operator.ne,'lt':operator.lt,'lte':operator.le,
       'gt':operator.gt,'gte':operator.ge,'in':lambda a,b:a in b}


def evaluate(checks, result):
    results = []
    for spec in checks:
        keys = set(spec)
        ops = list(keys & OPS.keys())
        require(len(ops)==1 and len(keys & {'field','event','metric','probe'})==1, f'Bad check {spec}')
        require(keys <= {'label','field','event','metric','tick','where','probe'} | OPS.keys(), f'Unknown check field: {spec}')
        op = ops[0]
        at = spec.get('tick')
        if 'event' in spec:
            value = sum(ev['kind']==spec['event'] and (at is None or ev['tick']==at) and
                        all(k in ev and ev[k]==v for k,v in spec.get('where',{}).items()) for ev in result['events'])
        else:
            require('where' not in spec, 'where filters event counts only')
            if 'probe' in spec:
                require(at is None,'Specify the tick on the probe')
                value = lookup(result['probes'],spec['probe'])
            elif 'metric' in spec:
                require(at is None,'Metrics apply to the entire run')
                value = lookup(result['profile'],spec['metric'])
            else:
                state = result['state'] if at is None else result['keyframes'][str(at)]
                value = lookup(state,spec['field'])
        results.append(dict(spec, actual=value, passed=bool(OPS[op](value,spec[op]))))
    return results


def validate(spec):
    require(isinstance(spec,dict) and spec.get('version',1)==1,'Expected scenario version 1')
    allowed = {'version','name','scene','ticks','options','inputs','checks','sample','captures','native','render_each','probes','watch'}
    require(not set(spec)-allowed, f'Unknown scenario keys: {sorted(set(spec)-allowed)}')
    check_timeline(spec.get('inputs',[]),0,spec.get('ticks'))
    require(type(spec.get('sample',0)) is int and spec.get('sample',0)>=0, 'Bad sample interval')
    for key in ('native','render_each'):
        require(type(spec.get(key,False)) is bool, f'{key} must be boolean')
    if 'scene' in spec:
        require(isinstance(spec['scene'],str),'scene must be a path')
    labels = set()
    for group in ('checks','captures','probes'):
        require(isinstance(spec.get(group,[]),list), f'{group} must be an array')
        for item in spec.get(group,[]):
            require(isinstance(item,dict), f'Bad {group} item')
            if group=='probes':
                name = item.get('name')
                require(isinstance(name,str) and name.isidentifier() and name not in labels,
                        'Each probe requires a unique name without dots')
                require('kind' in item and 'op' not in item,'Each probe requires kind and no op')
                labels.add(name)
            if group!='checks' or 'tick' in item:
                require(type(item.get('tick')) is int and 0<=item['tick']<=spec['ticks'],'Invalid tick for '+group)


def clip(inputs,start,end):
    for event in inputs:
        a = max(start+1,event['tick'])
        b = min(end,event['tick']+event.get('duration',1)-1)
        if a<=b:
            yield dict(event,tick=a,duration=b-a+1)


def run(rt, spec, *, fast=False, prefix=''):
    validate(spec)
    opened = rt.call('open',**{k:spec[k] for k in ('scene','options','native','watch') if k in spec})
    result = dict(version=1,scenario=spec,engine=rt.hello['engine'],mode=opened['mode'],
                  physics_hz=opened['physics_hz'],scene=opened['scene'],state=opened['state'],
                  keyframes={'0':opened['state']},events=[],samples=[],captures=[],profile={},probes={})
    markers = {c['tick'] for c in spec.get('checks',[]) if 'tick' in c and 'field' in c}
    probes = defaultdict(list)
    for probe in spec.get('probes',[]):
        probes[probe['tick']].append(probe)
    frames = defaultdict(list)
    for frame in spec.get('captures',[]):
        frames[frame['tick']].append(frame)
    sections = []
    sample = spec.get('sample',0 if fast else max(1,spec['ticks']//500))
    if fast:
        sample = 0
    for end in sorted(markers | set(probes) | set(frames) | {spec['ticks']}):
        if end>rt.tick:
            inputs = list(clip(spec.get('inputs',[]),rt.tick,end))
            part = rt.call('step',ticks=end-rt.tick,inputs=inputs,sample=sample,render_each=spec.get('render_each',False))
            result['events'].extend(part['events'])
            result['samples'].extend(part['samples'])
            result['state'] = part['state']
            result['keyframes'][str(end)] = part['state']
            sections.append(part['profile'])
        for probe in probes[end]:
            info = rt.call('query',**{k:v for k,v in probe.items() if k not in ('name','tick')})
            result['probes'][probe['name']] = dict(info,tick=end)
        for frame in frames[end]:
            params = {k:v for k,v in frame.items() if k!='tick'}
            params['name'] = f'{prefix}t{end:06}-{len(result["captures"]):04}.png'
            shot = rt.call('capture',**params)
            shot['path'] = Path(shot['path']).name
            if shot.get("legend"):
                shot["legend"] = Path(shot["legend"]).name
            shot.update({'pass':frame.get('pass','color')})
            result['captures'].append(shot)
    # Peak per section is conservative for p95 when keyframes split a long run.
    result['profile'] = {k:(sum if k=='elapsed_us' else max)(s[k] for s in sections) for k in sections[0]}
    result['sections'] = len(sections)
    result['checks'] = evaluate(spec.get('checks',[]),result)
    result['ok'] = all(c['passed'] for c in result['checks'])
    return result


def needs_render(spec):
    return bool(spec.get('captures') or spec.get('render_each'))


def difference(before, after):
    for group in ('scene','physics_hz','mode','events','samples','keyframes','state','probes'):
        if group=='probes' and not before.get(group) and not after.get(group):
            continue
        a,b = before[group],after[group]
        if a==b:
            continue
        if isinstance(a,list):
            for i,(x,y) in enumerate(itertools.zip_longest(a,b)):
                if x!=y:
                    return dict(section=group,index=i,expected=x,actual=y)
        return dict(section=group,expected=a,actual=b)
    return None


def experiment(project,spec,before=None):
    validate(spec)
    with Runtime(project,project.render or needs_render(spec)) as rt:
        result = run(rt,spec)
    if before is not None:
        result['divergence'] = difference(before,result)
        result['ok'] = result['ok'] and not result['divergence']
        result['metric_delta'] = {k:v-before['profile'][k] for k,v in result['profile'].items() if k in before['profile']}
        result['changed_images'] = [b['path'] for a,b in zip(before.get('captures',[]),result['captures'])
                                    if 'sha256' in a and a['sha256']!=b['sha256']]
    path = project.out/'trace.json'
    write_json(path,result)
    from report import report
    report(path)
    return {k:result[k] for k in ('ok','mode','engine','state','checks','profile','divergence','metric_delta','changed_images') if k in result} | {
        'events':dict(Counter(e['kind'] for e in result['events'])),
        'trace':str(path),'report':str(path.with_suffix('.html'))}


def matrix(project,plan):
    require(set(plan)<={'base','vary','fields','expect_pass'} and isinstance(plan.get('vary'),dict) and plan['vary'],
            'Matrix requires base, vary, and optional fields')
    base, vary = plan['base'], plan['vary']
    validate(base)
    require(not needs_render(base), 'Run captures separately from the matrix')
    axes = []
    count = 1
    for key,values in vary.items():
        if isinstance(values,dict):
            require(set(values)<={'start','stop','step'}, 'Bad range')
            values = range(values['start'],values['stop'],values.get('step',1))
        require(isinstance(values,(list,range)) and len(values)>0, f'Empty axis {key}')
        count *= len(values)
        require(count<=10000,'Matrix exceeds 10000 cases')
        axes.append(values)
    rows = []
    with Runtime(project) as rt:
        for combination in itertools.product(*axes):
            case = copy.deepcopy(base)
            params = dict(zip(vary,combination))
            for key,value in params.items():
                replace(case,key,value)
            data = run(rt,case,fast=True)
            state = data['state']
            fields = {k:lookup(state,k) for k in plan['fields']} if 'fields' in plan else state
            row = {'params':params,'ok':data['ok'],'state':fields,'failures':[c for c in data['checks'] if not c['passed']],
                   'events':dict(Counter(e['kind'] for e in data['events'])), 'profile':data['profile']}
            rows.append(row)
    failed = [r for r in rows if not r['ok']]
    output = project.out/'matrix.json'
    summary = {'ok':not failed,'total':len(rows),'passed':len(rows)-len(failed),
               'outcomes':dict(Counter(r['state']['outcome'] for r in rows if 'outcome' in r['state'])),
               'worst_step_us':max(r['profile']['step_max_us'] for r in rows)}
    if len(axes)==1:
        # Compress contiguous runs in the specified axis order.
        key = next(iter(vary))
        bands = []
        for passed,group in itertools.groupby(rows,lambda r:r['ok']):
            values = [row['params'][key] for row in group]
            bands.append(dict(first=values[0],last=values[-1],count=len(values),passed=passed))
        summary['bands'] = bands[:50]
    if 'expect_pass' in plan:
        require(len(axes)==1 and isinstance(plan['expect_pass'],list),'expect_pass needs a single axis and a list')
        actual = [r['params'][key] for r in rows if r['ok']]
        summary['ok'] = actual==plan['expect_pass']
        summary['expected_count'] = len(plan['expect_pass'])
        summary['unexpected_values'] = [v for v in actual if v not in plan['expect_pass']][:40]
        summary['missing_values'] = [v for v in plan['expect_pass'] if v not in actual][:40]
    if 'options.bot' in vary:
        summary['bots'] = {str(bot):dict(Counter(r['state'].get('outcome','unknown') for r in rows
                               if r['params']['options.bot']==bot)) for bot in axes[list(vary).index('options.bot')]}
    write_json(output,dict(version=1,plan=plan,summary=summary,rows=rows))
    return dict(summary,matrix=str(output),first_failure=failed[0]['params'] if failed and 'expect_pass' not in plan else None)


def plan_session(project, commands):
    require(isinstance(commands,list) and commands, 'Plan must be an array of commands')
    with Runtime(project,project.render or any(c['op']=='capture' for c in commands)) as rt:
        results=[]
        for i,cmd in enumerate(commands):
            try:
                results.append(rt.call(**cmd))
            except Exception as e:
                raise ValueError(f'Command {i+1} ({cmd.get("op")}): {e}') from e
        return {'ok':True,'results':results}
