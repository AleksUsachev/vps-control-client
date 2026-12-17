#!/usr/bin/env python3
"""Offline source checks. These are not native tunnel acceptance tests."""
import ast, stat, copy, importlib.util, json, os, re, subprocess, sys, tempfile, unittest, xml.etree.ElementTree as ET
from pathlib import Path
from unittest.mock import patch
ROOT=Path(__file__).resolve().parent
LIN=ROOT/'native/linux'
WIN=ROOT/'native/windows'
if LIN.exists():
    spec=importlib.util.spec_from_file_location('vcc_service',LIN/'vcc_service.py')
    svc=importlib.util.module_from_spec(spec);spec.loader.exec_module(svc)
def fixture():
    return {'log':{'loglevel':'debug','access':'example.log'},'inbounds':[{'protocol':'socks','tag':'entry','listen':'0.0.0.0','port':10808}],
            'outbounds':[{'protocol':'vless','tag':'proxy','settings':{'vnext':[{'address':'192.0.2.1','port':443,'users':[{'id':'00000000-0000-4000-8000-000000000001'}]}]}},{'protocol':'freedom','tag':'direct','settings':{}}],
            'routing':{'domainStrategy':'AsIs','rules':[{'type':'field','domain':['domain:ru'], 'outboundTag':'direct'}]}}
class Common(unittest.TestCase):
    def test_python_syntax(self):
        for p in ROOT.rglob('*.py'):
            if 'work' not in p.parts and 'dist' not in p.parts:ast.parse(p.read_text(),filename=str(p))
    def test_brand(self):
        for s in ('offline','online','working','recovery'):
            self.assertTrue((ROOT/'assets/tray'/f'{s}.png').read_bytes().startswith(b'\x89PNG\r\n\x1a\n'))
            self.assertTrue((ROOT/'assets/tray'/f'{s}.ico').read_bytes().startswith(b'\x00\x00\x01\x00'))
    def test_ui_state(self):
        s=(ROOT/'lib/main.dart').read_text()
        self.assertIn('if(stateChanged){setState(apply);updateTray();}',s)
        self.assertIn('ValueListenableBuilder<VlessStatus>(valueListenable:traffic',s)
        self.assertIn('!quitting&&ready',s)
        self.assertIn('await core.stop', (ROOT/'lib/desktop_backend.dart').read_text())
    def test_active_profile_switch(self):
        s=(ROOT/'lib/main.dart').read_text()
        self.assertIn('onTap:canSelectProfile&&e.id!=store.selectedId',s)
        self.assertIn('&&(idle||connected)',s)
        self.assertIn('VccImportGrid(onPaste:editable?paste:null',s)
        self.assertIn('!startPending&&!nativeStopPending&&!recovery',s)
        self.assertIn('await startProfile(target,replacing:true)',s)
        self.assertIn('core.switchProfile(name(profile),profile.profile.config)',s)
        self.assertIn('const appBuild=71',s)
        backend=(ROOT/'lib/desktop_backend.dart').read_text()
        self.assertIn("_connectProfile('switch',config)",backend)
        self.assertIn('if(poll!=null)await poll',backend)
        self.assertIn('await startProfile(profile)',s)
    def test_no_external_gate(self):
        s=(ROOT/'lib/main.dart').read_text().split('Future<void> toggle()')[1].split('Future<void> finishLateStart()')[0]
        self.assertNotIn('probeTrace',s)
        self.assertNotIn('vpnDomainHealth',s)
        self.assertNotIn('HttpClient',s)
    def test_secure_store(self):
        s=(ROOT/'lib/secure_store.dart').read_text()
        self.assertIn('FlutterSecureStorage()',s)
        self.assertNotIn('writeAsString',s)
    def test_platform_source(self):
        s=(ROOT/'pubspec.yaml').read_text()
        self.assertIn('version: 1.0.12+71',s)
        self.assertNotIn('mobile_scanner',s)
        self.assertIn('flutter_vless: 1.1.8+1',s)
    def test_no_bundled_profiles(self):
        for p in ROOT.rglob('*'):
            if p.is_file() and 'work' not in p.parts and 'dist' not in p.parts:
                self.assertNotIn(p.suffix.lower(),('.dmg','.apk','.exe','.deb','.mobileprovision','.p12','.jks'))
@unittest.skipUnless(LIN.exists(),'Windows archive')
class Linux(unittest.TestCase):
    def test_session_directory_under_systemd_umask(self):
        with tempfile.TemporaryDirectory() as td:
            p=Path(td)/'session-test'
            previous=os.umask(0o077)
            try:
                with patch.object(svc.os,'chown') as chown:
                    svc.prepare_session_directory(p,1234)
                chown.assert_called_once_with(p,0,1234)
                self.assertEqual(stat.S_IMODE(p.stat().st_mode),0o710)
                svc.safe_json_write(p/'test.json',{'test':True})
                self.assertEqual(stat.S_IMODE((p/'test.json').stat().st_mode),0o600)
            finally:os.umask(previous)
    def test_specific_rejection_code(self):
        session=svc.Session()
        session.directory=Path('/tmp')
        with patch.object(svc.subprocess,'run',return_value=subprocess.CompletedProcess([],1)):
            with self.assertRaisesRegex(svc.Failure,'XRAY_CONFIG_REJECTED'):
                session.validate_worker(['xray'],code='XRAY_CONFIG_REJECTED')
        self.assertEqual(svc.safe_failure_code(svc.Failure('CONFIG_REJECTED')),'CONFIG_REJECTED')
        self.assertEqual(svc.safe_failure_code(svc.Failure('NO_IPV4_UNDERLAY')),'NO_IPV4_UNDERLAY')
        self.assertEqual(svc.safe_failure_code(svc.Failure('/secret')),'START_FAILED')
        self.assertEqual(svc.safe_failure_code(PermissionError('private path')),'LOCAL_PERMISSION_DENIED')
    def test_preserve_routing(self):
        original=fixture();saved=copy.deepcopy(original)
        c=svc.profile_for_worker(original,12345,'u','secret',12346)
        self.assertEqual(original,saved)
        self.assertEqual(c['outbounds'][:2],saved['outbounds'])
        self.assertEqual(c['routing']['rules'][2:],saved['routing']['rules'])
        self.assertEqual(c['routing']['domainStrategy'],'AsIs')
        self.assertEqual(c['inbounds'][0]['tag'],'entry')
        self.assertEqual(c['inbounds'][0]['listen'],'127.0.0.1')
        self.assertEqual(c['inbounds'][0]['settings']['auth'],'password')
        self.assertEqual(c['log']['loglevel'],'none')
    def test_reject_ambiguous(self):
        for bad in ({'api':{}},{'METRICS':{}},{'reverse':{}},{'env':{}}):
            with self.assertRaises(svc.Failure):svc.profile_for_worker(fixture()|bad,12345,'u','p')
        c=fixture();c['outbounds'][1]['tag']='proxy'
        with self.assertRaises(svc.Failure):svc.profile_for_worker(c,12345,'u','p')
        c=fixture();c['inbounds'].append({'protocol':'socks','tag':'other'})
        c['routing']['rules'] += [{'inboundTag':['entry'],'outboundTag':'proxy'},{'inboundTag':['other'],'outboundTag':'direct'}]
        with self.assertRaises(svc.Failure):svc.profile_for_worker(c,12345,'u','p')
    def test_preserve_named_endpoint(self):
        c=fixture();c['outbounds'][0]['settings']['vnext'][0]['address']='test.example'
        c['outbounds'][0]['streamSettings']={'security':'reality','realitySettings':{'serverName':'test.example'}}
        out=svc.bootstrap_endpoints(c,lambda *a:[(2,1,6,'',('192.0.2.2',0))])
        self.assertEqual(out['dns']['hosts']['test.example'],['192.0.2.2'])
        self.assertEqual(out['outbounds'][0]['streamSettings']['realitySettings']['serverName'],'test.example')
        self.assertEqual(out['outbounds'][0]['settings']['vnext'][0]['address'],'test.example')
        self.assertEqual(out['outbounds'][0]['streamSettings']['sockopt']['domainStrategy'],'ForceIPv4')
    def test_dns_and_tun(self):
        c=svc.tun_config('vcc00000000',12345,'u','p',12346,True)
        self.assertFalse(c['inbounds'][0]['auto_route'])
        self.assertEqual(c['outbounds'][0]['server'],'127.0.0.1')
        self.assertEqual(c['dns']['servers'][0]['detour'],'xray')
        self.assertEqual(c['dns']['strategy'],'ipv4_only')
        self.assertEqual(set(i['listen'] for i in c['inbounds'][1:]),{'127.0.0.1','::1'})
        self.assertEqual(len(svc.tun_config('vcc00000000',12345,'u','p',12346,False)['inbounds'][0]['address']),1)
    def test_cleanup_exact(self):
        with tempfile.TemporaryDirectory() as td:
            j=Path(td)/'owned.json'
            j.write_text(json.dumps({'iface':'vcc01234567','nft':'vcc_01234567','uid':1234,'families':['-4','-6']}))
            with patch.object(svc,'JOURNAL',j),patch.object(svc,'nft_exists',side_effect=[True,False]),patch.object(svc,'rule_list',return_value=[{'priority':32766}]),patch.object(svc,'route_list',return_value=[]),patch.object(svc,'call') as cmd:
                self.assertTrue(svc.cleanup())
                self.assertFalse(j.exists())
                calls=[x.args for x in cmd.call_args_list]
                self.assertEqual(calls[0],(svc.NFT,'delete','table','inet','vcc_01234567'))
                for c in calls[1:]:
                    self.assertIn('del',c);self.assertNotIn('flush',c)
                self.assertTrue(any('vcc01234567' in c for c in calls))
    def test_keep_foreign_rule(self):
        with tempfile.TemporaryDirectory() as td:
            j=Path(td)/'owned.json'
            j.write_text(json.dumps({'iface':'vcc01234567','nft':'vcc_01234567','uid':1234,'families':['-4']}))
            with patch.object(svc,'JOURNAL',j),patch.object(svc,'nft_exists',return_value=False),patch.object(svc,'rule_list',return_value=[{'priority':18761,'table':'foreign'}]),patch.object(svc,'route_list',return_value=[]),patch.object(svc,'call') as cmd:
                self.assertFalse(svc.cleanup())
                self.assertTrue(j.exists())
                self.assertTrue(all('uidrange' in c.args for c in cmd.call_args_list if '18761' in c.args))
    def test_fail_closed_admission(self):
        with tempfile.TemporaryDirectory() as td:
            with patch.object(svc,'JOURNAL',Path(td)/'journal'),patch.object(svc,'families',return_value=['-4']),patch.object(svc,'rule_list',return_value=[{'priority':1000}]):
                with self.assertRaisesRegex(svc.Failure,'FOREIGN_POLICY_ROUTING'):svc.preflight('vcc00000000',1234)
    def test_service_worker_stop_capability(self):
        unit=(LIN/'vcc-client.service').read_text()
        caps=next(x.split('=',1)[1].split() for x in unit.splitlines() if x.startswith('CapabilityBoundingSet='))
        self.assertEqual(set(caps),{'CAP_NET_ADMIN','CAP_NET_RAW','CAP_SETUID','CAP_SETGID','CAP_CHOWN','CAP_DAC_OVERRIDE'})
        self.assertNotIn('CAP_KILL',caps)
        source=(LIN/'vcc_service.py').read_text()
        self.assertIn('signal_owned_worker(p,signal.SIGTERM,self.worker_identities.get(p))',source)
        self.assertIn('signal.pidfd_send_signal',source)
        self.assertIn('user=uid,group=gid,extra_groups=[],pass_fds=(fd,)',source)
        self.assertIn('NoNewPrivileges=yes',unit)
    def test_lease_and_scoping(self):
        s=(LIN/'vcc_service.py').read_text()
        self.assertIn('CLOCK_BOOTTIME',s);self.assertIn('LEASE_EXPIRED',s);self.assertIn("alive() and not STOP",s)
        self.assertNotIn('shell=True',s);self.assertNotIn("'-F'",s)
        self.assertIn('SocketMode=0660',(LIN/'vcc-client.socket').read_text())
        self.assertIn('ExecStopPost=',(LIN/'vcc-client.service').read_text())
    def test_shell_syntax(self):
        for p in [ROOT/'BUILD_LINUX.sh',LIN/'postinst',LIN/'prerm',LIN/'postrm']:
            subprocess.run(['bash','-n',str(p)],check=True)
@unittest.skipUnless(WIN.exists(),'Linux archive')
class Windows(unittest.TestCase):
    def test_manifest(self):
        t=ET.parse(WIN/'launcher.manifest')
        self.assertTrue(any(e.get('level')=='requireAdministrator' for e in t.iter()))
    def test_launcher(self):
        s=(WIN/'Launcher.cs').read_text()
        self.assertIn('ProgramFiles',s);self.assertIn('Global\\VCCDesktopLauncher1',s)
        self.assertIn('Run(app,"--recover",45000)',s)
        self.assertIn('UseShellExecute=false',s)
    def test_template_patch(self):
        with tempfile.TemporaryDirectory() as td:
            r=Path(td)/'windows/runner';(r/'resources').mkdir(parents=True)
            (r/'Runner.rc').write_text('VALUE "ProductName", "vcc_client"\n')
            (r/'runner.exe.manifest').write_text('<assembly xmlns="urn:schemas-microsoft-com:asm.v1"></assembly>')
            (r/'main.cpp').write_text('int APIENTRY wWinMain(HINSTANCE x) {\nreturn 0;\n}')
            subprocess.run([sys.executable,'-B',str(WIN/'prepare.py'),td],check=True)
            self.assertIn('CreateMutexW',(r/'main.cpp').read_text())
            self.assertIn('VPS Control Client',(r/'Runner.rc').read_text())
            ET.parse(r/'runner.exe.manifest')
    def test_installer(self):
        s=(WIN/'installer.iss').read_text()
        self.assertIn('AppMutex=',s);self.assertIn('InitializeUninstall()',s)
        self.assertIn('--recover-only',s);self.assertIn('PrivilegesRequired=admin',s)
if __name__=='__main__':unittest.main(verbosity=2)
