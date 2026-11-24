"""Drive the real EXR tile worker under a Windows 512 MiB commit limit.

No global memory pressure, existing-player manipulation, or full-image decode in
the test process. Drains production transport while requesting distant regions.
"""
import argparse
import ctypes as c
from ctypes import wintypes as w
import json
import os
from pathlib import Path
import socket
import subprocess
import threading
import time
from urllib.parse import urlsplit

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--source', type=Path, required=True)
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
root = Path(__file__).resolve().parents[2]
out = args.output.resolve();out.mkdir(parents=True, exist_ok=True)
ready, request, status = (out/name for name in ('ready.json', 'request.view', 'status.json'))
for path in (ready, request, status):
    path.unlink(missing_ok=True)
k = c.WinDLL('kernel32', use_last_error=True)
class Basic(c.Structure):
    _fields_ = [('process_time', c.c_longlong), ('job_time', c.c_longlong), ('flags', w.DWORD),
                ('min_working', c.c_size_t), ('max_working', c.c_size_t), ('active', w.DWORD),
                ('affinity', c.c_size_t), ('priority', w.DWORD), ('scheduling', w.DWORD)]
class Limits(c.Structure):
    _fields_ = [('basic', Basic), ('io', c.c_ulonglong*6), ('process_memory', c.c_size_t),
                ('job_memory', c.c_size_t), ('peak_process', c.c_size_t), ('peak_job', c.c_size_t)]
k.CreateJobObjectW.argtypes = [c.c_void_p, w.LPCWSTR];k.CreateJobObjectW.restype = w.HANDLE
k.SetInformationJobObject.argtypes = [w.HANDLE, c.c_int, c.c_void_p, w.DWORD]
k.AssignProcessToJobObject.argtypes = [w.HANDLE, w.HANDLE]
k.QueryInformationJobObject.argtypes = [w.HANDLE, c.c_int, c.c_void_p, w.DWORD, c.c_void_p]
k.CloseHandle.argtypes = [w.HANDLE]
job = k.CreateJobObjectW(None, None);assert job
limits = Limits();limits.basic.flags = 0x100 | 0x2000  # process memory + kill on close
limits.process_memory = 512*1024*1024
assert k.SetInformationJobObject(job, 9, c.byref(limits), c.sizeof(limits))
proc = None;stream = None;thread = None
started = time.monotonic()
def wait_json(path, condition, timeout=120):
    deadline = time.monotonic()+timeout
    while time.monotonic()<deadline:
        assert proc.poll() is None, ('worker exited', proc.returncode)
        try:
            value = json.loads(path.read_text())
        except (OSError, ValueError):
            value = {}
        if condition(value):
            return value
        time.sleep(.02)
    raise AssertionError(('worker timeout', path, value))
try:
    with (out/'worker.log').open('wb') as log:
        proc = subprocess.Popen([str(root/'portable_config/windows/viewer-image-worker-v4.exe'),
            '--tiles', str(args.source.resolve()), str(ready), str(request), str(status),
            str(root/'portable_config/cache/image-pyramid'), str(os.getpid())],
            stdout=log, stderr=log, creationflags=subprocess.CREATE_NO_WINDOW)
        # Worker blocks in accept() before allocating source pixels. Apply the
        # limit before connecting, even on machines with slow job assignment.
        assert k.AssignProcessToJobObject(job, w.HANDLE(int(proc._handle)))
        info = wait_json(ready, lambda v: bool(v.get('url')))
        request.write_text('1 .5 .5 1 1 1000 600')
        url = urlsplit(info['url']);stream = socket.create_connection((url.hostname, url.port), timeout=10)
        stream.settimeout(150)
        stream.sendall(f'GET {url.path} HTTP/1.1\r\nHost: localhost\r\n\r\n'.encode())
        def drain():
            try:
                while stream.recv(1024*1024):
                    pass
            except OSError:
                pass
        thread = threading.Thread(target=drain);thread.start()
        initial = wait_json(status, lambda v: v.get('phase')=='viewport')
        assert initial['storage']=='disk' and initial['source_ram_limit_mib']==128, initial
        report = {'first_viewport_ms': (time.monotonic()-started)*1000, 'initial': initial, 'regions': []}
        # More than the CPU tile-cache capacity, forcing actual LRU eviction.
        for index in range(40):
            x = (index*7919) % (info['width']-1200)
            y = (index*3571) % (info['height']-800)
            cx, cy = (info['width']/2-x)/1000, (info['height']/2-y)/600
            sx, sy = info['width']/1000, info['height']/600
            pending = request.with_suffix('.pending')
            pending.write_text(f'{index+2} {cx} {cy} {sx} {sy} 1000 600');pending.replace(request)
            state = wait_json(status, lambda v: v.get('id')==index+2, 10)
            assert state['source_step']==1
            report['regions'].append({'x': x, 'y': y, 'worker_peak_mib': state['worker_peak_mib']})
        assert k.QueryInformationJobObject(job, 9, c.byref(limits), c.sizeof(limits), None)
        report['peak_commit_mib'] = limits.peak_process/1048576
        report['limit_mib'] = 512
        assert 0<report['peak_commit_mib']<=512
        (out/'report.json').write_text(json.dumps(report, indent=2))
        print(json.dumps({k: v for k, v in report.items() if k!='regions'}), flush=True)
finally:
    k.CloseHandle(job)
    if stream:
        stream.close()
    if thread:
        thread.join(5)
    if proc:
        proc.wait(timeout=5)
