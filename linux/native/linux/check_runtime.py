"""Validate generated config schema against the actual pinned binaries, offline."""
import json, os, sys, tempfile, subprocess
from pathlib import Path
import vcc_service as svc
r=Path(sys.argv[1]).resolve()
# Documentation-only endpoint; Xray rejects unencrypted VLESS on non-private
# addresses. A TLS test fixture keeps that admission requirement intact.
cfg={
    'inbounds':[{'protocol':'socks','tag':'socks'}],
    'outbounds':[
        {'protocol':'vless','tag':'proxy',
         'settings':{'vnext':[{'address':'192.0.2.1','port':443,
             'users':[{'id':'00000000-0000-4000-8000-000000000001','encryption':'none'}]}]},
         'streamSettings':{'network':'tcp','security':'tls',
                           'tlsSettings':{'serverName':'example.invalid'}}},
        {'protocol':'freedom','tag':'direct','settings':{}}],
    'routing':{'rules':[{'type':'field','domain':['domain:example.invalid'],'outboundTag':'direct'}]}
}
env=dict(os.environ,XRAY_LOCATION_ASSET=str(r))
with tempfile.TemporaryDirectory() as td:
    d=Path(td)
    (d/'xray.json').write_text(json.dumps(svc.profile_for_worker(cfg,18808,'test','test-credential',18809)))
    (d/'tun.json').write_text(json.dumps(svc.tun_config('vcc00000000',18808,'test','test-credential',18810,True)))
    for cmd in ([r/'xray','version'],[r/'sing-box','version'],[r/'xray','run','-test','-config',d/'xray.json'],[r/'sing-box','check','-c',d/'tun.json']):
        subprocess.run([str(x) for x in cmd],env=env,check=True,timeout=30)
print('PINNED CORE CONFIG SCHEMA PASS / NO TUN STARTED')
