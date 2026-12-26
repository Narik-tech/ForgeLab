"""Integration contracts for live sessions, scenario checks and protocol transports."""
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'addons/forge_lab/cli'))
from engine import Runtime, Project, read_json, check_timeline, write_json
from experiments import run, difference, matrix, experiment
from project import install, restore
from server import Service


def project(path=ROOT):
    return Project(path,os.getenv('GODOT','godot'),timeout=20)


def sample(file):
    return read_json(ROOT/'scenarios'/(file+'.json'))


class RuntimeTests(unittest.TestCase):
    def test_native_input_edges_and_section_split(self):
        spec = {'scene':'res://tests/fixture.tscn','inputs':[{'action':'ui_accept','tick':2,'duration':3}],
                'checks':[{'field':'starts','tick':3,'eq':1}],'sample':1,'ticks':6}
        with Runtime(project()) as rt:
            out = run(rt,spec)
            self.assertEqual(out['mode'],'native')
            self.assertEqual([x['state']['starts'] for x in out['samples']],[0,1,1,1,1,1])
            self.assertEqual([x['state']['releases'] for x in out['samples']],[0,0,0,0,1,1])
            self.assertEqual(out['state'],dict(count=6,presses=3,starts=1,releases=1))
            with self.assertRaisesRegex(ValueError,'InputMap'):
                rt.call('step',inputs=[{'tick':7,'action':'unknown'}])
            with self.assertRaisesRegex(ValueError,'Checkpoints'):
                rt.call('save')

    def test_branch_restore_and_event_filters(self):
        with Runtime(project()) as rt:
            res = [rt.call(**c) for c in sample('branch')]
            self.assertEqual(res[3]['state']['player_hp'],75)
            self.assertEqual(res[5]['state']['player_hp'],100)
            self.assertEqual(res[6]['events'][0]['tick'],40)
            self.assertTrue(res[7]['clear_view'])
            self.assertEqual(rt.call('events',kind='damage')['total'],0)
            rt.call('load',name='windup')
            self.assertEqual(rt.call('step',ticks=31)['state'],res[3]['state'])
            rt.call('open')
            with self.assertRaisesRegex(ValueError,'checkpoint'):
                rt.call('load',name='windup')

    def test_all_attacks_and_seeded_branch(self):
        with Runtime(project()) as rt:
            for move,impact in zip(('sweep','slam','thrust','cleave','spin','lunge'),(40,63,28,50,45,34)):
                rt.call('open',options=dict(attack=move))
                rt.call('save')
                control=rt.call('step',ticks=80)
                damage = [e['tick'] for e in control['events'] if e['kind']=='damage']
                self.assertEqual(damage,[impact],move)
                rt.call('load')
                dodge=rt.call('step',ticks=80,inputs=[dict(tick=impact-10,action='dodge')])
                self.assertEqual(dodge['state']['player_hp'],100,move)
            rt.call('open',options={'bot':'intermediate','seed':8})
            rt.call('step',ticks=99)
            rt.call('save')
            first=rt.call('step',ticks=850,sample=20)
            rt.call('load')
            second=rt.call('step',ticks=850,sample=20)
            for key in ('state','events','samples'):
                self.assertEqual(first[key],second[key])

    def test_moving_proxies_and_nav(self):
        with Runtime(project()) as rt:
            result=run(rt,sample('spatial'))
            self.assertTrue(result['ok'],result['checks'])
            self.assertAlmostEqual(result['probes']['route']['length'],3.2,places=3)
            found=rt.call('query',kind='overlap',at='Player',height=1,radius=.1)
            self.assertEqual(found['hits'][0]['collider'],'Player')
            self.assertFalse(rt.call('query',kind='overlap',at=[0,1,1.6],radius=.1)['hits'])

    def test_timing_window(self):
        result=matrix(project(),sample('window'))
        self.assertTrue(result['ok'])
        self.assertEqual((result['passed'],result['total']),(15,60))

    def test_trace_and_regression(self):
        spec=sample('dodge')
        spec['name']='</script><x>'
        p=project()
        result=experiment(p,spec)
        self.assertTrue(result['ok'])
        self.assertNotIn('</script><x>',Path(result['report']).read_text(encoding='utf8'))
        before=read_json(Path(result['trace']))
        with Runtime(p) as rt:
            after=run(rt,spec)
            self.assertIsNone(difference(before,after))
            spec['inputs'][0]['tick']=38
            failed=run(rt,spec)
            self.assertFalse(failed['ok'])
            self.assertIn('index',difference(before,failed))

    def test_watch_and_action_contract(self):
        with Runtime(project()) as rt:
            self.assertIn('dodge',rt.call('open',watch={'pos':'Player:global_position'})['actions'])
            with self.assertRaisesRegex(ValueError,'Unknown adapter'):
                rt.call('step',inputs=[dict(tick=1,action='dogde')])
            result=rt.call('step',ticks=4,inputs=[dict(tick=1,action='forward',duration=3)])
            self.assertLess(result['state']['watch']['pos'][2],1.5)
            with self.assertRaisesRegex(ValueError,'Cannot watch'):
                rt.call('open',watch={'bad':'Missing:name'})

    def test_input_validation(self):
        for inputs in [[{'tick':0,'action':'dodge'}],[{'tick':1,'action':'a','strength':2}],
                       [{'tick':2,'action':'a','duration':3},{'tick':3,'action':'a'}]]:
            with self.assertRaises(ValueError):
                check_timeline(inputs,0,10)

    def test_server_sessions(self):
        svc=Service(project(),False)
        try:
            first=svc.call('open',{})['handle']
            second=svc.call('open',{})['handle']
            self.assertNotEqual(first,second)
            svc.call('step',dict(handle=first,ticks=47))
            self.assertEqual(svc.call('state',dict(handle=second))['state']['player_hp'],100)
            self.assertEqual(svc.call('state',dict(handle=first))['state']['player_hp'],75)
            with self.assertRaisesRegex(ValueError,'disabled'):
                svc.call('edit',dict(scene='res://demo/arena.tscn',commit=True))
            svc.call('close',dict(handle=first))
            with self.assertRaisesRegex(ValueError,'Invalid session'):
                svc.call('tree',dict(handle=first))
        finally:
            for rt in svc.live.values():
                rt.close()

    def test_stdio(self):
        for mode in ('rpc','mcp'):
            with subprocess.Popen([sys.executable,str(ROOT/'forge.py'),mode],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as proc:
                def call(method,**args):
                    req={'jsonrpc':'2.0','id':5,'method':method,'params':args}
                    proc.stdin.write(json.dumps(req)+'\n')
                    proc.stdin.flush()
                    out=json.loads(proc.stdout.readline())
                    self.assertEqual(out['id'],5)
                    return out['result']
                def tool(name,**args):
                    if mode=='rpc':
                        return call(name,**args)
                    out=call('tools/call',name=name,arguments=args)
                    self.assertFalse(out['isError'],out)
                    return json.loads(out['content'][0]['text'])
                if mode=='mcp':
                    self.assertIn('supportedVersions',call('server/discover'))
                    self.assertEqual(call('initialize',protocolVersion='2025-11-25')['protocolVersion'],'2025-11-25')
                    self.assertGreater(len(call('tools/list')['tools']),10)
                else:
                    self.assertIn('tools',call('describe'))
                handle=tool('open')['handle']
                self.assertEqual(tool('step',handle=handle,ticks=43)['state']['player_hp'],75)
                tool('close',handle=handle)
                proc.stdin.close()

    def test_install_and_restore(self):
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)
            (path/'project.godot').write_text('config_version=5\n')
            install(path)
            self.assertTrue((path/'forge.py').is_file())
            with self.assertRaises(ValueError):
                install(path)
            scene=path/'main.tscn'
            content=b'[gd_scene format=3]\n[node name="Root" type="Camera3D"]\n'
            scene.write_bytes(content)
            p=project(path)
            req={'scene':'res://main.tscn','ops':[dict(op='set',path='.',property='fov',value=57)]}
            preview=p.batch('edit',req)
            self.assertEqual(scene.read_bytes(),content)
            receipt=p.batch('edit',dict(req,expected_sha256=preview['sha256'],commit=True))
            self.assertTrue(receipt['ok'],receipt)
            self.assertNotEqual(scene.read_bytes(),content)
            with self.assertRaises(ValueError):
                restore(p,req['scene'],receipt['previous_sha256'],'f'*64)
            restore(p,req['scene'],receipt['previous_sha256'],receipt['sha256'])
            self.assertEqual(scene.read_bytes(),content)


if __name__=='__main__':
    unittest.main()
