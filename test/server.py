import json, subprocess, sys
from http.server import *
PG=sys.argv[1:]
class H(BaseHTTPRequestHandler):
    def do_POST(s):
        fn=s.path.split('/rpc/')[1]; b=json.loads(s.rfile.read(int(s.headers['Content-Length'])))
        assert s.path.startswith('/rest/v1/rpc/') and s.headers['apikey']=='test'
        lit=lambda v: 'null' if v is None else "'"+(json.dumps(v,ensure_ascii=False) if isinstance(v,(dict,bool)) else str(v)).replace("'","''")+"'"
        q=f"\\set VERBOSITY verbose\nset role anon;\nselect to_json({fn}({', '.join(k+' => '+lit(v) for k,v in b.items())}));"
        r=subprocess.run(['psql',*PG,'-X','-q','-At','-v','ON_ERROR_STOP=1'],input=q,capture_output=True,text=True)
        code=200 if r.returncode==0 else 401 if '42501' in r.stderr else 400
        print(fn,code,{k:v for k,v in b.items() if k!='p_key'},r.stderr[:200],flush=True)
        o=(r.stdout if code==200 else json.dumps({'message':r.stderr})).encode()
        s.send_response(code); s.end_headers(); s.wfile.write(o)
    def log_message(s,*a): pass
HTTPServer(('127.0.0.1',5599),H).serve_forever()
