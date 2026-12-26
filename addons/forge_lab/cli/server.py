"""A small synchronous stdio service. One Godot child per active handle."""
from __future__ import annotations
import base64
import json
import secrets
import sys
import time
from pathlib import Path
from engine import OPS, VERSION, Runtime, Project, require, write_json
from experiments import experiment, matrix
from project import index

LEGACY = ('2024-11-05','2025-03-26','2025-06-18','2025-11-25')
MODERN = '2026-07-28'
INFO = {'name':'forge-lab','version':VERSION}
HELP = ('Use index to find scenes. Open a session and pass its handle to tree, step, state, query, capture or close. '
        'Use run for repeatable checks. Ticks start at 1. All node paths are relative to the opened root. '
        'Project code is trusted. Scene commits need --allow-edit and the preview hash.')
TEXT,NUM,INT,BOOL,OBJ = ({'type':t} for t in ('string','number','integer','boolean','object'))
STRINGS = {'type':'array','items':TEXT}
OBJECTS = {'type':'array','items':OBJ}
POINT = {'oneOf':[TEXT,{'type':'array','items':NUM,'minItems':3,'maxItems':3}]}
INPUTS = {'type':'array','items':{'type':'object','properties':{'tick':INT,'action':TEXT,'strength':NUM,'duration':INT},
         'required':['tick','action'],'additionalProperties':False}}
LIVE = {'handle':TEXT}
SCENE = {'scene':TEXT,'options':OBJ,'native':BOOL,'watch':OBJ}


def tool(name,desc,fields,required=()):
    return {'name':name,'description':desc,'inputSchema':{'type':'object','properties':fields,
            'required':(['handle'] if 'handle' in fields else [])+list(required),'additionalProperties':False}}


TOOLS = [
    tool('index','Find scenes, symbols, actions and dependencies. Match by substring.',dict(match=TEXT,limit=INT)),
    tool('open','Start paused at tick 0. Omit scene for main. Use res:// paths. Set render=true for screenshots.',dict(SCENE,render=BOOL)),
    tool('tree','List live nodes and optional property values. Filter by subtree path and Godot type.',dict(LIVE,path=TEXT,depth=INT,type=TEXT,fields=STRINGS,limit=INT)),
    tool('state','Read the current game state.',LIVE),
    tool('step','Advance ticks from paused state. Inputs use absolute tick, action, optional duration and strength. sample is tick interval. Returns events and timings.',dict(LIVE,ticks=INT,inputs=INPUTS,sample=INT,render_each=BOOL,until=TEXT),['ticks']),
    tool('events','Filter recent events by kind, inclusive since tick and limit.',dict(LIVE,kind=TEXT,since=INT,limit=INT)),
    tool('query','Probe a 3D scene. ray/path take from + to, camera takes target, overlap takes at + radius. bounds, animation and skeleton use node.',{**LIVE,'kind':{'type':'string','enum':['ray','path','camera','overlap','bounds','animation','skeleton']},'from':POINT,'to':POINT,'at':POINT,'target':POINT,'radius':NUM,'height':NUM,'from_height':NUM,'to_height':NUM,'areas':BOOL,'mask':INT,'layers':INT,'node':TEXT,'clip':TEXT,'detail':BOOL,'offset':INT,'limit':INT,'tolerance':NUM},['kind']),
    tool('capture','Capture a PNG. Optional orbit {target,height,distance,yaw,pitch} in metres and degrees. inline=false returns only metadata.',{**LIVE,'pass':{'type':'string','enum':['color','collision','navigation','skeleton','ids','depth','unshaded','overdraw']},'orbit':OBJ,'range':NUM,'inline':BOOL}),
    tool('save','Create or replace an in-memory gameplay checkpoint. Requires a branching adapter.',dict(LIVE,name=TEXT)),
    tool('load','Restore a named gameplay checkpoint and its event history.',dict(LIVE,name=TEXT)),
    tool('close','Stop this session and release its checkpoints.',LIVE),
    tool('run','Run a fresh scenario. checks examples: {"field":"player_hp","eq":100}, {"event":"damage","eq":0}. Captures include tick and pass.',dict(SCENE,ticks=INT,inputs=INPUTS,sample=INT,checks=OBJECTS,captures=OBJECTS,probes=OBJECTS,name=TEXT,version=INT,render_each=BOOL),['ticks']),
    tool('matrix','Sweep existing fields in base scenario. vary maps dot paths to arrays or {start,stop,step}.',dict(base=OBJ,vary=OBJ,fields=STRINGS,expect_pass={'type':'array'}),['base','vary']),
    tool('edit','Inspect a saved .tscn. Preview ops (set/add/instance/connect) before commit. schema=true returns property information. Committing requires expected_sha256.',dict(scene=TEXT,ops=OBJECTS,scope=TEXT,depth=INT,limit=INT,fields=STRINGS,schema=BOOL,commit=BOOL,expected_sha256=TEXT),['scene'])
]
BY_NAME = {t['name']:t for t in TOOLS}


def validate(value,schema):
    if 'oneOf' in schema:
        require(type(value) in (str,list),'Expected path or [x,y,z]')
        return validate(value,schema['oneOf'][int(isinstance(value,list))])
    types = {'object':(dict,), 'boolean':(bool,), 'array':(list,), 'integer':(int,), 'number':(int,float), 'string':(str,)}
    require(type(value) in types[schema['type']], 'Expected '+schema['type'])
    if 'enum' in schema:
        require(value in schema['enum'],f"Choose one of {schema['enum']}")
    if 'properties' in schema:
        missing = set(schema.get('required',[]))-set(value)
        require(not missing,f'Missing {missing}')
        for k,v in value.items():
            require(k in schema['properties'],f'Unknown argument: {k}')
            validate(v,schema['properties'][k])
    if 'items' in schema:
        require(schema.get('minItems',0)<=len(value)<=schema.get('maxItems',100000),'Invalid array size')
        for item in value:
            validate(item,schema['items'])


class Service:
    def __init__(self,project,allow_edit):
        self.project = project
        self.allow_edit = allow_edit
        self.live = {}

    def call(self,method,params):
        require(method in BY_NAME, 'Unknown tool '+method)
        validate(params,BY_NAME[method]['inputSchema'])
        args = params.copy()
        if method=='index':
            return index(self.project,**args)
        if method=='edit':
            require(self.allow_edit or not args.get('commit'), 'Scene commits disabled. Start with --allow-edit.')
            return self.project.batch('edit',args)
        if method in ('run','matrix'):
            project = Project(self.project.path,self.project.godot,self.project.timeout,self.project.render)
            return (experiment if method=='run' else matrix)(project,args)
        if method=='open':
            for key,rt in list(self.live.items()):
                if rt.process.poll() is not None:
                    self.live.pop(key).close()
            require(len(self.live)<4,'Close a session before opening another (max 4).')
            rt = Runtime(self.project,args.pop('render',self.project.render))
            rt.__enter__()
            try:
                result = rt.call('open',**args)
                handle = secrets.token_hex(10)
                self.live[handle] = rt
                return dict(result,handle=handle,render=rt.render)
            except BaseException:
                rt.close()
                raise
        handle = args.pop('handle')
        require(handle in self.live,'Invalid session handle. Use open first.')
        if method=='close':
            self.live.pop(handle).close()
            return {'ok':True}
        args.pop('inline',None)
        return self.live[handle].call(method,**args)

    def dispatch(self,method,params,mode):
        if mode=='rpc':
            if method=='describe':
                return {'tools':TOOLS,'version':VERSION}
            return self.call(method,params)
        if method=='server/discover':
            return dict(supportedVersions=[MODERN],capabilities={'tools':{}},instructions=HELP,
                        _meta={'io.modelcontextprotocol/serverInfo':INFO})
        if method=='initialize':
            version = params.get('protocolVersion')
            return dict(protocolVersion=version if version in LEGACY else LEGACY[-1],capabilities={'tools':{}},
                        serverInfo=INFO,instructions=HELP)
        if method=='ping':
            return {}
        if method=='tools/list':
            return {'tools':TOOLS}
        if method!='tools/call':
            raise NotImplementedError(method)
        name,args = params['name'],params.get('arguments',{})
        try:
            result = self.call(name,args)
            text = json.dumps(result,ensure_ascii=False,allow_nan=False)
            if len(text)>24000:
                path = self.project.out / f'result-{time.time_ns()}.json'
                write_json(path,result)
                brief = {k:result[k] for k in ('ok','handle','tick','state','sha256','error') if k in result}
                text = json.dumps(dict(brief,truncated=True,full_result=str(path)))
            content = [{'type':'text','text':text}]
            if name=='capture' and args.get('inline',True):
                frame = Path(result['path'])
                if frame.stat().st_size<=4_000_000:
                    content.append({'type':'image','mimeType':'image/png','data':base64.b64encode(frame.read_bytes()).decode()})
            return {'content':content,'isError':not result['ok']}
        except Exception as e:
            return {'isError':True,'content':[{'type':'text','text':str(e)}]}


def serve(project,mode,allow_edit):
    service = Service(project,allow_edit)
    try:
        for line in sys.stdin.buffer:
            msg = {'jsonrpc':'2.0','id':None}
            try:
                req = json.loads(line)
                require(isinstance(req,dict) and req.get('jsonrpc')=='2.0' and isinstance(req.get('method'),str),'Invalid request')
                if 'id' not in req:
                    continue
                msg['id'] = req['id']
                params = req.get('params',{})
                require(isinstance(params,dict),'Expected named parameters')
                version = params.get('_meta',{}).get('io.modelcontextprotocol/protocolVersion')
                if mode=='mcp' and version and version!=MODERN:
                    msg['error'] = dict(code=-32022,message='Unsupported protocol version',data={'supported':[MODERN],'requested':version})
                else:
                    result = service.dispatch(req['method'],params,mode)
                    if mode=='mcp' and (version==MODERN or req['method']=='server/discover'):
                        result['resultType'] = 'complete'
                    msg['result'] = result
            except Exception as e:
                code = -32700 if isinstance(e,json.JSONDecodeError) else (-32601 if isinstance(e,NotImplementedError) else -32602)
                msg['error'] = dict(code=code,message=str(e))
            print(json.dumps(msg,allow_nan=False),flush=True)
    finally:
        for rt in service.live.values():
            rt.close()
