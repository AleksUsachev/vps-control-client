"""Privileged *CI only* check: isolated network namespace, no real VPN endpoint.
Requires private network AND mount namespaces, with a matching sysfs. All interface, route and NFT operations stay in
that disposable network namespace. The real Xray worker runs unprivileged.
"""
import copy
import json
import socket
import os
import pwd
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch
import vcc_service as svc

def ip(*args):
    subprocess.run([svc.IP,*args],check=True,stdout=subprocess.DEVNULL,timeout=10)

def socket_acceptance(base, config, second, peer):
    # Exercise the actual newline-delimited control protocol and single
    # service lease as a non-root desktop process, not merely Session.start.
    address=str(base/'ci-control.sock')
    with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as listener:
        listener.bind(address);os.chmod(address,0o666);listener.listen(1)
        pid=os.fork()
        if pid==0:
            try:
                listener.close()
                os.setgroups([]);os.setgid(peer);os.setuid(peer)
                with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as client:
                    client.settimeout(90);client.connect(address)
                    with client.makefile('rwb') as stream:
                        n=0
                        def rpc(op,profile=None):
                            nonlocal n
                            n+=1;req={'id':n,'op':op}
                            if profile is not None:req['config']=profile
                            stream.write(json.dumps(req).encode()+b'\n');stream.flush()
                            reply=json.loads(stream.readline())
                            assert reply['id']==n
                            return reply
                        assert rpc('status')['result']['state']=='DISCONNECTED'
                        assert rpc('start',config)['result']['state']=='CONNECTED'
                        for profile in (second,config,second):
                            reply=rpc('switch',profile)
                            assert reply['error'] is None,reply['error']
                            assert reply['result']['state']=='CONNECTED'
                            assert rpc('status')['result']['state']=='CONNECTED'
                        rejected=rpc('switch',{})
                        assert rejected['error']=='CONFIG_REJECTED',rejected
                        assert rejected['result']['state']=='DISCONNECTED'
                        assert rpc('start',config)['result']['state']=='CONNECTED'
                        assert rpc('stop')['result']['state']=='DISCONNECTED'
                os._exit(0)
            except BaseException as e:
                print('ISOLATED SOCKET ACCEPTANCE FAILED:',type(e).__name__,str(e),file=sys.stderr,flush=True)
                os._exit(1)
        listener.settimeout(10)
        try:
            conn,_=listener.accept()
            svc.serve(conn)
        finally:
            _,status=os.waitpid(pid,0)
        assert os.waitstatus_to_exitcode(status)==0
    print('ISOLATED SOCKET RPC START / SWITCH A-B-A-B / REJECTED REPLACEMENT / STOP PASS')

def main():
    # PID 1's namespace links require privileges that the packaged unit
    # intentionally lacks. The trusted CI launcher reads them before drop.
    if len(sys.argv)!=4 or os.geteuid()!=0:
        raise SystemExit('REFUSED: root private network and mount namespaces required')
    host_net,host_mnt=map(int,sys.argv[2:4])
    if any(os.stat(f'/proc/self/ns/{kind}').st_ino==inode for kind,inode in (('net',host_net),('mnt',host_mnt))):
        raise SystemExit('REFUSED: test shares host namespace')
    if not stat.S_ISCHR(Path('/dev/net/tun').stat().st_mode):
        raise SystemExit('TUN device unavailable on CI runner')
    # Match the actual packaged service capability set, not unrestricted root.
    capability_bits={'CAP_CHOWN':0,'CAP_DAC_OVERRIDE':1,'CAP_KILL':5,'CAP_SETGID':6,
                     'CAP_SETUID':7,'CAP_NET_ADMIN':12,'CAP_NET_RAW':13}
    service=Path(__file__).with_name('vcc-client.service').read_text()
    listed=next(line.split('=',1)[1].split() for line in service.splitlines() if line.startswith('CapabilityBoundingSet='))
    expected=sum(1<<capability_bits[x] for x in listed)
    proc=dict(line.split(':',1) for line in Path('/proc/self/status').read_text().splitlines() if ':' in line)
    assert 'CAP_KILL' not in listed
    assert int(proc['CapBnd'],16)==expected and int(proc['CapEff'],16)==expected
    assert proc['NoNewPrivs'].strip()=='1'
    print('PACKAGED SERVICE CAPABILITY RESTRICTIONS / NO NEW PRIVILEGES PASS')
    from check_signal_capability import main as signal_acceptance
    signal_acceptance(host_net)
    # Fresh network namespace: fake underlay, no veth/physical uplink.
    ip('link','set','lo','up')
    ip('link','add','smoke0','type','dummy')
    ip('link','set','smoke0','up')
    if not Path('/sys/class/net/smoke0/statistics').is_dir():
        raise SystemExit('ISOLATED_SYSFS_MISMATCH: sysfs is not mounted for the test namespace')
    ip('-4','addr','add','192.0.2.2/24','dev','smoke0')
    ip('-4','route','add','default','via','192.0.2.1','dev','smoke0')
    if '-6' in svc.families():
        ip('-6','addr','add','2001:db8::2/64','dev','smoke0','nodad')
        ip('-6','route','add','default','via','2001:db8::1','dev','smoke0')
    baseline=svc.route_fingerprint()
    # Synthetic TEST-NET profile. Only the local forwarding proof is used;
    # neither Xray nor sing-box can contact a real public server here.
    config={'inbounds':[{'protocol':'socks','tag':'entry'}],'outbounds':[
        {'protocol':'vless','tag':'proxy','settings':{'vnext':[{'address':'192.0.2.1','port':443,
         'users':[{'id':'00000000-0000-4000-8000-000000000001','encryption':'none'}]}]},
         'streamSettings':{'network':'tcp','security':'tls','tlsSettings':{'serverName':'example.invalid'}}},
        {'tag':'direct','protocol':'freedom','settings':{}}],
        'routing':{'rules':[{'type':'field','domain':['domain:example.invalid'],'outboundTag':'direct'}]}}
    worker=pwd.getpwnam('nobody')
    previous=os.umask(0o077)
    try:
        with tempfile.TemporaryDirectory(prefix='vcc-isolated-ci-') as td:
            base=Path(td);base.chmod(0o755)
            runtime=base/'runtime';shutil.copytree(Path(sys.argv[1]).resolve(),runtime)
            runtime.chmod(0o755)
            for name in ('xray','sing-box'):(runtime/name).chmod(0o755)
            for f in runtime.iterdir():
                if f.is_file() and f.name not in ('xray','sing-box'):f.chmod(0o644)
            root=base/'service';root.mkdir(mode=0o700);root.chmod(0o711)
            with patch.object(svc,'ROOT',root),patch.object(svc,'JOURNAL',root/'owned.json'),patch.object(svc,'XRAY',str(runtime/'xray')),patch.object(svc,'SING',str(runtime/'sing-box')),patch.object(svc.pwd,'getpwnam',return_value=worker):
                session=svc.Session()
                peer=1000 if worker.pw_uid!=1000 else 1001
                second=copy.deepcopy(config)
                second['outbounds'][0]['settings']['vnext'][0]['users'][0]['id']='00000000-0000-4000-8000-000000000002'
                second['outbounds'][0]['settings']['vnext'][0]['address']='192.0.2.3'
                def clean():
                    assert session.state=='disconnected' and not svc.JOURNAL.exists()
                    assert svc.route_fingerprint()==baseline
                    assert not any(l['ifname'].startswith('vcc') for l in svc.ji('link','show'))
                    assert not session.parts and session.directory is None
                def start(profile):
                    session.start(profile,peer)
                    assert session.state=='connected',session.report()['diagnostic']
                    assert session.report()['diagnostic']=='TUN_ROUTES_AND_LOCAL_FORWARDING_CONFIRMED'
                    session.health()
                    assert session.state=='connected',session.report()['diagnostic']
                    assert stat.S_IMODE(session.directory.stat().st_mode)==0o710
                try:
                    # Same session/service lease: A -> confirmed teardown -> B -> A.
                    start(config);old_iface=session.iface
                    session.stop();clean()
                    start(second);assert session.iface!=old_iface
                    session.stop();clean()
                    # A rejected replacement must still leave the direct network.
                    try:session.start({},peer)
                    except svc.Failure:pass
                    else:raise AssertionError('malformed replacement accepted')
                    clean()
                    start(config)
                finally:
                    session.stop()
                clean()
                socket_acceptance(base,config,second,peer)
                assert not svc.JOURNAL.exists()
                assert svc.route_fingerprint()==baseline
                assert not any(l['ifname'].startswith('vcc') for l in svc.ji('link','show'))
    finally:
        os.umask(previous)
    print('ISOLATED LIVE LINUX TUN / UNPRIVILEGED XRAY / UMASK 0077 / PROFILE A-B-A / FAILED REPLACEMENT / CLEANUP PASS')

if __name__=='__main__':main()
