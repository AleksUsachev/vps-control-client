"""CI regression under the actual restricted unit: exact cross-UID signal.
Only creates and signals its own temporary child; no system services changed.
"""
import os
import pwd
import signal
import subprocess
import sys
from pathlib import Path
import vcc_service as svc

def main():
    if os.geteuid()!=0 or os.stat('/proc/self/ns/net').st_ino==os.stat('/proc/1/ns/net').st_ino:
        raise SystemExit('REFUSED: root in private test network required')
    fields=dict(line.split(':',1) for line in Path('/proc/self/status').read_text().splitlines() if ':' in line)
    assert not int(fields['CapEff'],16)&(1<<5),'CAP_KILL must be absent'
    svc.worker_signal_supported()
    worker=pwd.getpwnam('nobody')
    for sig in (signal.SIGTERM,signal.SIGKILL):
        child=subprocess.Popen([sys.executable,'-c','import time;time.sleep(30)'],
                               user=worker.pw_uid,group=worker.pw_gid,extra_groups=[])
        try:
            # Signal 0 checks permission without sending a signal. Reproduce the
            # old service's cross-UID failure under its unchanged restrictions.
            try:os.kill(child.pid,0)
            except PermissionError:pass
            else:raise AssertionError('old direct cross-UID signal unexpectedly allowed')
            svc.signal_owned_worker(child,sig,(worker.pw_uid,worker.pw_gid))
            assert child.wait(timeout=5)==-sig
        finally:
            if child.poll() is None:
                svc.signal_owned_worker(child,signal.SIGKILL,(worker.pw_uid,worker.pw_gid))
                child.wait(timeout=5)
    print('PREVIOUS CROSS-UID SIGNAL DENIED / SCOPED PIDFD SIGTERM AND SIGKILL PASS / NO CAP_KILL')

if __name__=='__main__':main()
