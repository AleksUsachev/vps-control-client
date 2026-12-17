from pathlib import Path
import struct,sys
r=Path(sys.argv[1])
def pe(p):
    with p.open('rb') as f:
        assert f.read(2)==b'MZ',p.name
        f.seek(60);off=struct.unpack('<I',f.read(4))[0];f.seek(off)
        assert f.read(4)==b'PE\x00\x00' and struct.unpack('<H',f.read(2))[0]==0x8664,p.name
for n in ('vcc_client.exe','VPS-Control-Client.exe','flutter_windows.dll'):
    pe(r/n)
assert (r/'data/flutter_assets').is_dir()
for n in ('xray.exe','wintun.dll','tun2socks.exe'):
    found=list(r.rglob(n));assert len(found)==1,n;pe(found[0])
for n in ('geoip.dat','geosite.dat'):
    found=list(r.rglob(n));assert len(found)==1 and found[0].stat().st_size>10000,n
print('WINDOWS X64 RUNTIME AND FLUTTER ASSET AUDIT PASS')
