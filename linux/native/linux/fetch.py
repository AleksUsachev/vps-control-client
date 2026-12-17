"""Fetch only exact pinned release assets, checked against upstream SHA-256."""
import argparse, hashlib, io, json, os, re, tarfile, urllib.request, zipfile
from pathlib import Path
LIMIT=200*1024*1024
RELEASES=[
 ('XTLS/Xray-core','v26.11.9','Xray-linux-64.zip','xray'),
 ('SagerNet/sing-box','v1.14.6','sing-box-1.14.6-linux-amd64.tar.gz','sing-box'),
]
def get(url,limit):
    with urllib.request.urlopen(urllib.request.Request(url,headers={'User-Agent':'VPS-Control-Client-build/1.0.10'}),timeout=120) as r:
        if not r.geturl().startswith('https://'):raise RuntimeError('HTTPS required')
        data=r.read(limit+1)
        if len(data)>limit:raise RuntimeError('download too large')
        return data
def write(p,data,mode):
    if not data or len(data)>LIMIT:raise RuntimeError('invalid asset member')
    p.write_bytes(data);p.chmod(mode)
def main():
    a=argparse.ArgumentParser()
    a.add_argument('output',type=Path)
    a.add_argument('--xray-sha256',default=os.getenv('VCC_XRAY_SHA256'))
    a.add_argument('--singbox-sha256',default=os.getenv('VCC_SINGBOX_SHA256'))
    args=a.parse_args();d=args.output;d.mkdir(parents=True,exist_ok=False)
    manifest=[]
    for (repo,tag,name,kind),manual in zip(RELEASES,[args.xray_sha256,args.singbox_sha256]):
        meta=json.loads(get('https://api.github.com/repos/'+repo+'/releases/tags/'+tag,4*1024*1024))
        if meta.get('tag_name')!=tag:raise RuntimeError('release mismatch')
        assets=[x for x in meta['assets'] if x['name']==name]
        if len(assets)!=1:raise RuntimeError('asset unavailable: '+name)
        asset=assets[0];expected=asset.get('digest') or ''
        if manual:
            if not re.fullmatch('[a-fA-F0-9]{64}',manual):raise RuntimeError('invalid provided SHA-256')
            if expected and expected.lower()!='sha256:'+manual.lower():raise RuntimeError('upstream digest mismatch')
            expected='sha256:'+manual.lower()
        if not re.fullmatch(r'sha256:[a-f0-9]{64}',expected):raise RuntimeError('upstream SHA256 absent; provide independently verified digest')
        url='https://github.com/'+repo+'/releases/download/'+tag+'/'+name
        if asset['browser_download_url']!=url:raise RuntimeError('unexpected release URL')
        raw=get(url,LIMIT);digest=hashlib.sha256(raw).hexdigest()
        if 'sha256:'+digest!=expected:raise RuntimeError('SHA256 mismatch: '+name)
        if kind=='xray':
            with zipfile.ZipFile(io.BytesIO(raw)) as z:
                for n in ('xray','geoip.dat','geosite.dat','LICENSE'):
                    info=z.getinfo(n)
                    if info.file_size>LIMIT or info.is_dir():raise RuntimeError('invalid ZIP member')
                    write(d/('LICENSE.xray' if n=='LICENSE' else n),z.read(info),0o755 if n=='xray' else 0o644)
        else:
            with tarfile.open(fileobj=io.BytesIO(raw),mode='r:gz') as t:
                for n in ('sing-box','LICENSE'):
                    m=t.getmember('sing-box-1.14.6-linux-amd64/'+n)
                    if not m.isfile() or not 0<m.size<=LIMIT:raise RuntimeError('invalid TAR member')
                    write(d/('LICENSE.sing-box' if n=='LICENSE' else n),t.extractfile(m).read(LIMIT+1),0o755 if n=='sing-box' else 0o644)
        manifest.append({'repo':repo,'tag':tag,'asset':name,'sha256':digest});print(kind,'SHA256 PASS')
    (d/'runtime-manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
if __name__=='__main__':main()
