#!/usr/bin/python3
"""VCC desktop VPN service. Root handles only generated network primitives;
the imported profile runs in a separate unprivileged Xray account.
Protocol: local AF_UNIX, socket permissions authorize explicitly enrolled users.
No external management listener, no shell execution, no persistent VPN policy.
"""
import copy, ipaddress, json, os, pwd, re, secrets, select, shutil, signal, socket, struct, subprocess, sys, time, threading
from pathlib import Path

ROOT = Path('/run/vcc-client')
JOURNAL = ROOT / 'owned.json'
XRAY = '/usr/lib/vcc-client/runtime/xray'
SING = '/usr/lib/vcc-client/runtime/sing-box'
IP = '/usr/sbin/ip'
NFT = '/usr/sbin/nft'
TABLE = 18760
PREF = (18760, 18761, 18762)
MAX = 2*1024*1024+65536
LEASE = 12.0
STOP = False
PROXY_TYPES = {'vless','vmess','shadowsocks','trojan','socks','http','hysteria','wireguard'}

class Failure(Exception):
    pass

def need(ok, code):
    if not ok: raise Failure(code)

def now():
    return time.clock_gettime(time.CLOCK_BOOTTIME)

def call(*args, check=True, data=None, timeout=6):
    p = subprocess.run(args, input=data, text=True, stdout=subprocess.PIPE,
                       stderr=subprocess.DEVNULL, timeout=timeout, env={'PATH':'/usr/sbin:/usr/bin','LANG':'C'})
    if check and p.returncode: raise Failure('NETWORK_COMMAND_FAILED')
    return p

def ji(*args):
    return json.loads(call(IP,'-j',*args).stdout)

def safe_json_write(path, data, uid=None, gid=None):
    tmp = path.with_suffix('.tmp')
    fd = os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600)
    with os.fdopen(fd,'w') as f:
        json.dump(data,f,separators=(',',':'),ensure_ascii=False)
        f.flush(); os.fsync(f.fileno())
        if uid is not None: os.fchown(f.fileno(),uid,gid)
    os.replace(tmp,path)

def prepare_session_directory(path, gid):
    # The systemd service uses UMask=0077. mkdir(0710) alone becomes 0700,
    # leaving the isolated worker unable to traverse to its own 0600 config.
    # Start private, assign the dedicated group, then set the exact mode.
    path.mkdir(mode=0o700)
    try:
        os.chown(path,0,gid)
        os.chmod(path,0o710)
    except Exception:
        path.rmdir()
        raise

def safe_failure_code(e):
    if isinstance(e,Failure):
        code=str(e)
        if re.fullmatch(r'[A-Z][A-Z0-9_]{1,39}',code):return code
    if isinstance(e,PermissionError):return 'LOCAL_PERMISSION_DENIED'
    if isinstance(e,subprocess.TimeoutExpired):return 'WORKER_TIMEOUT'
    if isinstance(e,OSError):return 'START_OS_ERROR'
    return 'START_FAILED'

def valid_tag(s):
    return isinstance(s,str) and 0 < len(s) <= 128 and not any(ord(c)<32 for c in s)

def no_duplicates(pairs):
    out={}
    for k,v in pairs:
        need(k not in out,'AMBIGUOUS_JSON')
        out[k]=v
    return out

def profile_for_worker(raw, port, user, password, proof_port=None):
    need(isinstance(raw,dict),'CONFIG_REJECTED')
    c=copy.deepcopy(raw)
    need(not any(k.lower() in ('api','metrics','reverse','env') for k in c),'CONFIG_REJECTED')
    out=c.get('outbounds'); need(isinstance(out,list) and 0<len(out)<=128,'CONFIG_REJECTED')
    need(all(isinstance(x,dict) and x.get('protocol') in PROXY_TYPES|{'freedom','blackhole','dns','loopback'} for x in out),'UNSUPPORTED_TRANSPORT')
    # Preserve the full graph, tags, DNS and ordered rules. Require a remote
    # default for R1; refuse ambiguous listener-specific rules rather than flatten.
    tags=[x['tag'] for x in out if 'tag' in x]
    need(all(valid_tag(t) for t in tags) and len(tags)==len(set(tags)),'AMBIGUOUS_TAGS')
    need(out[0]['protocol'] in PROXY_TYPES,'NO_REMOTE_DEFAULT')
    if not out[0].get('tag'):
        out[0]['tag']='vcc-r1-default'
        need(out[0]['tag'] not in tags,'AMBIGUOUS_TAGS')
    proxy=out[0]['tag']
    routing=c.setdefault('routing',{})
    need(isinstance(routing,dict),'CONFIG_REJECTED')
    rules=routing.setdefault('rules',[])
    need(isinstance(rules,list) and all(isinstance(r,dict) for r in rules),'CONFIG_REJECTED')
    orig=c.get('inbounds',[])
    need(isinstance(orig,list) and all(isinstance(i,dict) and i.get('protocol') in ('socks','http','tun') for i in orig),'CONFIG_REJECTED')
    in_tags={i['tag'] for i in orig if valid_tag(i.get('tag'))}
    used=set()
    for r in rules:
        it=r.get('inboundTag',[])
        need(isinstance(it,list) and all(valid_tag(t) for t in it),'CONFIG_REJECTED')
        used.update(set(it)&in_tags)
    need(len(used)<=1,'AMBIGUOUS_INBOUND_ROUTING')
    tag=next(iter(used),next((i['tag'] for i in orig if valid_tag(i.get('tag'))),'vcc-r1-in'))
    need(tag not in {x.get('tag') for x in out},'AMBIGUOUS_TAGS')
    # Force only the numeric DoH service used by our TUN frontend through
    # the remote default. Other authored rules, including RU direct, stay ordered.
    rules.insert(0,{'type':'field','inboundTag':[tag],'ip':['8.8.8.8'],'port':443,'outboundTag':proxy})
    if proof_port is not None:
        proof_tag='vcc-r1-proof-'+str(proof_port)
        need(proof_tag not in [x.get('tag') for x in out],'AMBIGUOUS_TAGS')
        out.append({'tag':proof_tag,'protocol':'freedom','settings':{'redirect':f'127.0.0.1:{proof_port}'}})
        rules.insert(0,{'type':'field','inboundTag':[tag],'ip':['198.18.100.100'],'port':proof_port,'outboundTag':proof_tag})
    c['inbounds']=[{'listen':'127.0.0.1','port':port,'protocol':'socks','tag':tag,
                    'settings':{'auth':'password','accounts':[{'user':user,'pass':password}],'udp':True},
                    'sniffing':{'enabled':True,'destOverride':['http','tls','quic'],'routeOnly':True}}]
    c['log']={'loglevel':'none','access':'none','error':'none'}
    return c

def bootstrap_endpoints(config, resolver=socket.getaddrinfo):
    """Populate Core DNS hosts before the tunnel intercepts DNS, without
    changing the authored endpoint name (TLS/REALITY SNI stays intact).
    R1 supports named vnext/servers/address endpoints with IPv4 bootstrap.
    WireGuard peers with named endpoints are rejected rather than looped.
    """
    for outbound in config['outbounds']:
        if outbound.get('protocol') not in PROXY_TYPES: continue
        settings=outbound.get('settings',{})
        need(isinstance(settings,dict),'CONFIG_REJECTED')
        addresses=[]
        for key in ('vnext','servers'):
            for node in settings.get(key,[]) or []:
                if isinstance(node,dict) and isinstance(node.get('address'),str):addresses.append(node['address'])
        if isinstance(settings.get('address'),str):addresses.append(settings['address'])
        if outbound['protocol']=='wireguard':
            for peer in settings.get('peers',[]):
                endpoint=peer.get('endpoint','')
                host=endpoint.rsplit(':',1)[0].strip('[]')
                try:ipaddress.ip_address(host)
                except ValueError:raise Failure('NAMED_WIREGUARD_ENDPOINT_UNSUPPORTED')
        names=[]
        for a in set(addresses):
            try:ipaddress.ip_address(a);continue
            except ValueError:pass
            need(re.fullmatch(r'[A-Za-z0-9._-]{1,253}',a),'INVALID_ENDPOINT')
            names.append(a)
        if not names:continue
        dns=config.setdefault('dns',{})
        need(isinstance(dns,dict),'CONFIG_REJECTED')
        hosts=dns.setdefault('hosts',{})
        need(isinstance(hosts,dict),'CONFIG_REJECTED')
        # Preserve numeric explicit host mappings, reject compound/alias ones.
        for host in names:
            existing=hosts.get(host)
            if existing is not None:
                values=existing if isinstance(existing,list) else [existing]
                try:need(bool(values) and all(ipaddress.ip_address(x).version==4 for x in values),'ENDPOINT_HOST_MAPPING_UNSUPPORTED')
                except ValueError:raise Failure('ENDPOINT_HOST_MAPPING_UNSUPPORTED')
            else:
                try:
                    values=sorted({x[4][0] for x in resolver(host,None,socket.AF_INET,socket.SOCK_STREAM)})
                    need(bool(values),'ENDPOINT_BOOTSTRAP_FAILED')
                    hosts[host]=values
                except OSError:raise Failure('ENDPOINT_BOOTSTRAP_FAILED')
        stream=outbound.setdefault('streamSettings',{})
        sockopt=stream.setdefault('sockopt',{})
        need(sockopt.get('domainStrategy','AsIs') in ('AsIs','UseIP','UseIPv4','ForceIP','ForceIPv4'),'ENDPOINT_FAMILY_UNSUPPORTED')
        sockopt['domainStrategy']='ForceIPv4'
    return config

def tun_config(iface, port, username, password, dnsport, ipv6):
    addresses=['198.18.0.1/30']+(['fd73:7663:63::1/126'] if ipv6 else [])
    dnsins=[{'type':'direct','tag':'vcc-dns4','listen':'127.0.0.1','listen_port':dnsport,'override_address':'8.8.8.8','override_port':53}]
    if ipv6: dnsins.append({'type':'direct','tag':'vcc-dns6','listen':'::1','listen_port':dnsport,'override_address':'8.8.8.8','override_port':53})
    return {'log':{'disabled':True},'dns':{'servers':[{'type':'https','tag':'protected-doh','server':'8.8.8.8','server_port':443,
                'path':'/dns-query','tls':{'enabled':True,'server_name':'dns.google'},'detour':'xray'}],
                'final':'protected-doh','strategy':'ipv4_only'},
            'inbounds':[{'type':'tun','tag':'vcc-tun','interface_name':iface,'address':addresses,'mtu':1400,
                         'auto_route':False,'stack':'system'}]+dnsins,
            'outbounds':[{'type':'socks','tag':'xray','server':'127.0.0.1','server_port':port,
                          'version':'5','username':username,'password':password}],
            'route':{'rules':[{'inbound':[x['tag'] for x in dnsins],'action':'hijack-dns'},
                              {'port':53,'action':'hijack-dns'}],'final':'xray'}}

def available_port(dual=False):
    # Allocate ephemeral port for the authenticated loopback listener.
    # Xray/sing-box will bind immediately; any race is a safe admission failure.
    with socket.socket() as s:
        s.bind(('127.0.0.1',0))
        return s.getsockname()[1]

def families():
    return ['-4']+(['-6'] if not Path('/proc/sys/net/ipv6/conf/all/disable_ipv6').exists() or
                    Path('/proc/sys/net/ipv6/conf/all/disable_ipv6').read_text().strip()=='0' else [])

def rule_list(family):
    return ji(family,'rule','show')

def route_list(family, table):
    p=call(IP,'-j',family,'route','show','table',str(table),check=False)
    if p.returncode:
        # iproute2 returns error when a numeric FIB table has never existed.
        return []
    return json.loads(p.stdout)

def route_fingerprint():
    res=[]
    for f in families():
        for r in route_list(f,'main'):
            if r.get('dst')=='default':
                res.append((f,r.get('dev'),r.get('gateway'),r.get('metric'),r.get('protocol')))
    return sorted(res,key=repr)

def preflight(iface, uid):
    need(not JOURNAL.exists(),'RECOVERY_REQUIRED')
    fs=families()
    # Do not stack with foreign routing software. Standard desktop rules only.
    for f in fs:
        need(all(r.get('priority') in (0,32766,32767) for r in rule_list(f)),'FOREIGN_POLICY_ROUTING')
        need(not route_list(f,TABLE),'FOREIGN_ROUTE_TABLE')
    for l in ji('link','show'):
        name=l.get('ifname','')
        need(name!=iface and not re.match(r'^(tun|tap|wg|utun|tailscale|vcc)[0-9a-z_-]*$',name,re.I),'FOREIGN_TUNNEL')
    # Detect a route to the reserved TUN subnet which is more specific than
    # default. A copied route or foreign VPN must not be overwritten.
    reserved=[ipaddress.ip_network('198.18.0.0/15'),ipaddress.ip_network('fd73:7663:63::/64')]
    for f in fs:
        for r in route_list(f,'main'):
            if r.get('dst') in (None,'default'): continue
            try: net=ipaddress.ip_network(r['dst'],strict=False)
            except ValueError: continue
            need(not any(net.version==x.version and net.overlaps(x) for x in reserved),'TUN_ADDRESS_CONFLICT')
    need(any(f=='-4' for f,*_ in route_fingerprint()),'NO_IPV4_UNDERLAY')
    return fs

def nft_exists(name):
    p=call(NFT,'-j','list','tables',check=False)
    need(p.returncode==0,'NFT_UNAVAILABLE')
    return any(x.get('table',{}).get('name')==name and x.get('table',{}).get('family')=='inet' for x in json.loads(p.stdout).get('nftables',[]))

def cleanup():
    if not JOURNAL.exists(): return True
    try:
        j=json.loads(JOURNAL.read_text())
        iface=j['iface']; name=j['nft']; uid=int(j['uid']); fs=j['families']
        need(re.fullmatch(r'vcc[0-9a-f]{8}',iface) and name=='vcc_'+iface[3:] and uid>0 and fs in (['-4'],['-4','-6']),'INVALID_JOURNAL')
        # Exact selectors only. No global firewall flush or default route replacement.
        if nft_exists(name): call(NFT,'delete','table','inet',name)
        for f in fs:
            call(IP,f,'rule','del','pref',str(PREF[2]),'lookup',str(TABLE),check=False)
            call(IP,f,'rule','del','pref',str(PREF[1]),'uidrange',f'{uid}-{uid}','prohibit',check=False)
            call(IP,f,'rule','del','pref',str(PREF[0]),'uidrange',f'{uid}-{uid}','lookup','main',check=False)
            call(IP,f,'route','del','default','dev',iface,'table',str(TABLE),check=False)
        # A foreign rule at the reserved priority is not deleted. Keep a
        # recovery marker instead of falsely confirming clean state.
        need(not nft_exists(name),'RECOVERY_REQUIRED')
        for f in fs:
            need(not any(r.get('priority') in PREF for r in rule_list(f)),'RECOVERY_REQUIRED')
            need(not any(r.get('dev')==iface for r in route_list(f,TABLE)),'RECOVERY_REQUIRED')
        JOURNAL.unlink()
        return True
    except Exception:
        return False

def read_exact(s,n):
    b=bytearray()
    while len(b)<n:
        chunk=s.recv(n-len(b))
        need(bool(chunk),'SOCKS_EOF')
        b.extend(chunk)
    return bytes(b)

def verify_socks(port,user,password):
    u=user.encode();p=password.encode()
    with socket.create_connection(('127.0.0.1',port),timeout=.6) as s:
        s.sendall(b'\x05\x01\x02')
        need(read_exact(s,2)==b'\x05\x02','SOCKS_AUTH_UNAVAILABLE')
        s.sendall(bytes([1,len(u)])+u+bytes([len(p)])+p)
        need(read_exact(s,2)==b'\x01\x00','SOCKS_AUTH_FAILED')

def worker_signal_supported():
    # pidfd is a stable reference to a Linux process, unlike a reusable PID.
    need(hasattr(os,'pidfd_open') and hasattr(signal,'pidfd_send_signal'),'WORKER_SIGNAL_UNAVAILABLE')
    try:
        fd=os.pidfd_open(os.getpid())
        os.close(fd)
    except OSError:raise Failure('WORKER_SIGNAL_UNAVAILABLE')

def signal_owned_worker(process,sig,identity=None):
    need(sig in (signal.SIGTERM,signal.SIGKILL),'WORKER_SIGNAL_FAILED')
    if process.poll() is not None:return
    if identity is None:
        # Root-owned sing-box is the service's own same-UID child.
        process.send_signal(sig)
        return
    uid,gid=identity
    need(uid>0 and gid>=0,'INVALID_WORKER_ACCOUNT')
    try:fd=os.pidfd_open(process.pid)
    except ProcessLookupError:
        if process.poll() is not None:return
        raise Failure('WORKER_SIGNAL_FAILED')
    try:
        # Only the inherited pidfd and a fixed TERM/KILL enum reach this
        # short-lived helper; its UID is the same dedicated UID as Xray.
        # No CAP_KILL, no shell, and no lookup of arbitrary external PIDs.
        helper="""import signal,sys
try: signal.pidfd_send_signal(int(sys.argv[1]),int(sys.argv[2]))
except ProcessLookupError: pass
"""
        result=subprocess.run([sys.executable,'-I','-B','-c',helper,str(fd),str(int(sig))],
            user=uid,group=gid,extra_groups=[],pass_fds=(fd,),
            stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,
            timeout=5,env={'PATH':'/usr/sbin:/usr/bin','LANG':'C'})
        need(result.returncode==0 or process.poll() is not None,'WORKER_SIGNAL_FAILED')
    finally:os.close(fd)

class Session:
    def __init__(self):
        self.parts=[];self.worker_identities={};self.directory=None;self.iface=None;self.started=0;self.underlay=None
        self.code='IDLE';self.state='disconnected';self.total=(0,0);self.last=None
        self.initial=(0,0);self.proof=None;self.next_policy_check=0
    def spawn(self,args,uid=None,gid=None):
        opts={}
        if uid is not None: opts=dict(user=uid,group=gid,extra_groups=[])
        p=subprocess.Popen(args,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,
                           cwd=self.directory,env={'PATH':'/usr/sbin:/usr/bin','LANG':'C','XRAY_LOCATION_ASSET':str(Path(XRAY).parent)},**opts)
        self.parts.append(p)
        if uid is not None:self.worker_identities[p]=(uid,gid)
        return p
    def validate_worker(self,args,uid=None,gid=None,code='CONFIG_REJECTED'):
        opts={} if uid is None else dict(user=uid,group=gid,extra_groups=[])
        p=subprocess.run(args,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,cwd=self.directory,
                         env={'PATH':'/usr/sbin:/usr/bin','LANG':'C','XRAY_LOCATION_ASSET':str(Path(XRAY).parent)},timeout=15,**opts)
        need(p.returncode==0,code)
    def start(self,profile,peer_uid,alive=lambda:True):
        need(self.state=='disconnected','BUSY')
        self.state='connecting';self.code='STARTING';stage='ADMISSION'
        try:
            worker_signal_supported()
            account=pwd.getpwnam('vcc-xray')
            uid,gid=account.pw_uid,account.pw_gid
            need(uid>0 and uid!=peer_uid,'INVALID_WORKER_ACCOUNT')
            token=secrets.token_hex(4);iface='vcc'+token;name='vcc_'+token
            fs=preflight(iface,uid);need(not nft_exists(name),'NFT_COLLISION')
            self.underlay=route_fingerprint();self.iface=iface
            port=available_port();dnsport=available_port()
            while dnsport==port:dnsport=available_port()
            usr='vcc';pw=secrets.token_hex(24)
            self.proof=socket.socket()
            self.proof.bind(('127.0.0.1',0));self.proof.listen(1);self.proof.settimeout(3)
            proof_port=self.proof.getsockname()[1]
            stage='PROFILE'
            xconf=bootstrap_endpoints(profile_for_worker(profile,port,usr,pw,proof_port))
            sconf=tun_config(iface,port,usr,pw,dnsport,'-6' in fs)
            stage='SESSION_DIRECTORY'
            directory=ROOT/('session-'+token)
            prepare_session_directory(directory,gid)
            self.directory=directory
            xp=self.directory/'xray.json';sp=self.directory/'tun.json'
            safe_json_write(xp,xconf,uid,gid);safe_json_write(sp,sconf)
            # Config check before any route mutation.
            stage='XRAY_VALIDATE'
            self.validate_worker([XRAY,'run','-test','-config',str(xp)],uid,gid,code='XRAY_CONFIG_REJECTED')
            stage='TUN_VALIDATE'
            self.validate_worker([SING,'check','-c',str(sp)],code='TUN_CONFIG_REJECTED')
            need(alive() and not STOP,'LEASE_LOST')
            safe_json_write(JOURNAL,{'iface':iface,'nft':name,'uid':uid,'families':fs})
            stage='XRAY_START'
            x=self.spawn([XRAY,'run','-config',str(xp)],uid,gid)
            deadline=now()+4
            while now()<deadline:
                need(x.poll() is None,'XRAY_EXIT')
                try: verify_socks(port,usr,pw);break
                except (OSError,Failure): time.sleep(.1)
            else: raise Failure('SOCKS_NOT_READY')
            stage='TUN_START'
            s=self.spawn([SING,'run','-c',str(sp)])
            deadline=now()+5
            while now()<deadline:
                need(s.poll() is None,'TUN_WORKER_EXIT')
                if Path('/sys/class/net',iface,'statistics').is_dir():
                    # DNS listener also has to accept TCP before redirecting OS traffic.
                    try:
                        with socket.create_connection(('127.0.0.1',dnsport),timeout=.3): pass
                        break
                    except OSError: pass
                time.sleep(.1)
            else: raise Failure('TUN_NOT_READY')
            need(alive() and not STOP,'LEASE_LOST')
            need(self.underlay==route_fingerprint(),'NETWORK_CHANGED')
            stage='ROUTES'
            for f in fs:
                call(IP,f,'route','add','default','dev',iface,'table',str(TABLE))
                call(IP,f,'rule','add','pref',str(PREF[0]),'uidrange',f'{uid}-{uid}','lookup','main')
                call(IP,f,'rule','add','pref',str(PREF[1]),'uidrange',f'{uid}-{uid}','prohibit')
                call(IP,f,'rule','add','pref',str(PREF[2]),'lookup',str(TABLE))
            # Only DNS output, only our random table. No permanent resolv.conf
            # edits, no firewall policy replacement and no imported root rules.
            stage='DNS_REDIRECT'
            nft=f"add table inet {name}\nadd chain inet {name} output {{ type nat hook output priority -101; policy accept; }}\n"
            for proto in ('tcp','udp'):
                nft+=f"add rule inet {name} output meta skuid != {uid} {proto} dport 53 redirect to :{dnsport}\n"
            call(NFT,'-f','-',data=nft)
            stage='ROUTE_PROOF'
            for f,target in [('-4','1.1.1.1')]+([('-6','2606:4700:4700::1111')] if '-6' in fs else []):
                r=ji(f,'route','get',target,'uid',str(peer_uid))
                need(r and r[0].get('dev')==iface,'ROUTE_PROOF_FAILED')
            need(ji('-4','route','get','1.1.1.1','uid',str(uid))[0].get('dev')!=iface,'UPSTREAM_LOOP')
            need(nft_exists(name) and all(p.poll() is None for p in self.parts),'WORKER_NOT_READY')
            # Private forwarding proof: kernel TUN -> sing-box -> authenticated
            # Xray SOCKS -> local challenge. No public IP or DNS precondition.
            stage='LOCAL_FORWARDING_PROOF'
            nonce=secrets.token_bytes(24);answer=secrets.token_bytes(24)
            def responder():
                try:
                    with self.proof.accept()[0] as c:
                        c.settimeout(2)
                        if read_exact(c,len(nonce))==nonce:c.sendall(answer)
                except (OSError,Failure):pass
            thread=threading.Thread(target=responder,daemon=True);thread.start()
            try:
                with socket.create_connection(('198.18.100.100',proof_port),timeout=2) as c:
                    c.settimeout(2);c.sendall(nonce)
                    need(read_exact(c,len(answer))==answer,'LOCAL_FORWARDING_PROOF_FAILED')
            except OSError:raise Failure('LOCAL_FORWARDING_PROOF_FAILED')
            finally:thread.join(timeout=3)
            # Keep the challenge port reserved until Stop so its exact rule can
            # never redirect to a subsequently created unrelated local service.
            need(alive() and not STOP,'LEASE_LOST')
            self.initial=self.read_counts();self.last=None;self.started=now()
            self.state='connected'; self.code='TUN_ROUTES_AND_LOCAL_FORWARDING_CONFIRMED'
            xp.unlink(missing_ok=True);sp.unlink(missing_ok=True)
        except Exception as e:
            code=safe_failure_code(e)
            # Static stage and sanitized identifier only: no profile, URLs or raw exceptions.
            print(f'VCC_START_FAILURE stage={stage} code={code}',file=sys.stderr,flush=True)
            self.stop(code)
            raise Failure(code)
    def replace(self,profile,peer_uid,alive=lambda:True):
        # Same authenticated socket/session. No intermediate reply or new
        # lease between stop and start. Never stack or bypass failed cleanup.
        need(self.state in ('connected','disconnected'),'RECOVERY_REQUIRED')
        if self.state=='connected':
            self.stop('SWITCHING')
        need(self.state=='disconnected' and not JOURNAL.exists(),'RECOVERY_REQUIRED')
        need(alive() and not STOP,'LEASE_LOST')
        self.next_policy_check=0
        self.start(profile,peer_uid,alive)
    def read_counts(self):
        base=Path('/sys/class/net',self.iface,'statistics')
        return (int((base/'rx_bytes').read_text()),int((base/'tx_bytes').read_text()))
    def stop(self,code='IDLE'):
        self.state='disconnecting'
        # Release routing/DNS first, then terminate only our own subprocesses.
        clean=cleanup()
        for p in reversed(self.parts):
            signal_owned_worker(p,signal.SIGTERM,self.worker_identities.get(p))
        for p in reversed(self.parts):
            try:p.wait(timeout=4)
            except subprocess.TimeoutExpired:
                signal_owned_worker(p,signal.SIGKILL,self.worker_identities.get(p));p.wait(timeout=2)
        self.parts=[];self.worker_identities.clear()
        if self.proof:self.proof.close();self.proof=None
        if self.directory: shutil.rmtree(self.directory,ignore_errors=True)
        self.directory=None
        if not clean: clean=cleanup()
        self.state='disconnected' if clean else 'unknown'
        self.code=code if clean else 'RECOVERY_REQUIRED';self.iface=None;self.last=None
    def health(self):
        if self.state!='connected':return
        try:
            need(all(p.poll() is None for p in self.parts),'WORKER_EXIT')
            need(self.underlay==route_fingerprint(),'NETWORK_CHANGED')
            need(Path('/sys/class/net',self.iface).exists(),'TUN_LOST')
            if now()>=self.next_policy_check:
                self.next_policy_check=now()+4
                for f in families():
                    rules=rule_list(f)
                    need(all(any(r.get('priority')==p for r in rules) for p in PREF),'ROUTE_DRIFT')
                    need(any(r.get('dst')=='default' and r.get('dev')==self.iface for r in route_list(f,TABLE)),'ROUTE_DRIFT')
                need(nft_exists('vcc_'+self.iface[3:]),'DNS_REDIRECT_LOST')
        except Exception as e:self.stop(str(e) if isinstance(e,Failure) else 'NETWORK_CHANGED')
    def report(self):
        dur=down=up=ds=us=0
        if self.state=='connected':
            try:
                cur=self.read_counts();t=now()
                down=max(0,cur[0]-self.initial[0]);up=max(0,cur[1]-self.initial[1])
                dur=int(t-self.started)
                if self.last:
                    pt,pd,pu=self.last;delta=max(.1,t-pt);ds=max(0,int((down-pd)/delta));us=max(0,int((up-pu)/delta))
                self.last=(t,down,up)
            except Exception:self.stop('TUN_LOST')
        return {'state':self.state.upper(),'duration':dur,'download':down,'upload':up,'downloadSpeed':ds,'uploadSpeed':us,'diagnostic':self.code}

def send(conn, id, result=None, error=None):
    conn.sendall((json.dumps({'id':id,'result':result,'error':error},separators=(',',':'))+'\n').encode())

def serve(conn):
    session=Session()
    peer=struct.unpack('3i',conn.getsockopt(socket.SOL_SOCKET,socket.SO_PEERCRED,12))[1]
    conn.settimeout(1);buf=bytearray();last=now()
    def alive():
        try:
            if select.select([conn],[],[],0)[0]:
                return bool(conn.recv(1,socket.MSG_PEEK|socket.MSG_DONTWAIT))
            return True
        except OSError:return False
    try:
        need(peer>0,'INVALID_PEER')
        if JOURNAL.exists() and not cleanup(): session.state='unknown';session.code='RECOVERY_REQUIRED'
        while not STOP:
            if session.state=='connected' and now()-last>LEASE:session.stop('LEASE_EXPIRED')
            session.health()
            try: data=conn.recv(65536)
            except socket.timeout: continue
            if not data:break
            if session.state=='connected' and now()-last>LEASE:session.stop('LEASE_EXPIRED')
            buf.extend(data);need(len(buf)<=MAX,'REQUEST_TOO_LARGE')
            while b'\n' in buf:
                line,_,rest=buf.partition(b'\n');buf=bytearray(rest)
                req=json.loads(line,object_pairs_hook=no_duplicates)
                need(isinstance(req,dict) and type(req.get('id')) is int,'INVALID_REQUEST')
                id=req['id'];op=req.get('op');last=now()
                try:
                    if op=='status':pass
                    elif op=='start':
                        if not session.state=='disconnected':raise Failure('BUSY')
                        session.start(req.get('config'),peer,alive)
                    elif op=='switch':
                        session.replace(req.get('config'),peer,alive)
                    elif op=='stop':
                        session.stop()
                        need(session.state=='disconnected','RECOVERY_REQUIRED')
                    else:raise Failure('UNKNOWN_REQUEST')
                    send(conn,id,session.report())
                except Failure as e:send(conn,id,session.report(),str(e))
                last=now()
    except Exception as e:
        # Fixed code only: no configuration or raw exception messages.
        print(f'VCC_CONTROL_FAILURE code={safe_failure_code(e)}',file=sys.stderr,flush=True)
    finally:
        try:session.stop()
        finally:conn.close()

def signal_stop(*_):
    global STOP
    STOP=True

def main():
    if len(sys.argv)==2 and sys.argv[1]=='cleanup':
        return 0 if cleanup() else 1
    need(os.geteuid()==0,'ROOT_REQUIRED')
    need(os.environ.get('LISTEN_FDS')=='1' and int(os.environ.get('LISTEN_PID','0'))==os.getpid(),'SOCKET_ACTIVATION_REQUIRED')
    signal.signal(signal.SIGTERM,signal_stop);signal.signal(signal.SIGINT,signal_stop)
    with socket.socket(fileno=3) as listener:
        listener.settimeout(1)
        while not STOP:
            try:conn,_=listener.accept()
            except socket.timeout:continue
            serve(conn)
    return 0

if __name__=='__main__':
    try:sys.exit(main())
    except Exception as e:
        print(f'VCC_SERVICE_FAILURE code={safe_failure_code(e)}',file=sys.stderr,flush=True)
        sys.exit(1)
