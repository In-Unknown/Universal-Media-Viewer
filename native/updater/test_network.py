"""Exercise the real HttpWebRequest download loop against local faulting HTTP sources."""
import hashlib
import http.server
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[2]
PAYLOAD = bytes(range(256)) * 2048
DIGEST = hashlib.sha256(PAYLOAD).hexdigest()


def main():
    work = Path(tempfile.mkdtemp(prefix='umv-updater-network-'))
    state = {'case': '', 'requests': []}

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            try:
                self.respond()
            except (BrokenPipeError, ConnectionResetError, OSError):
                pass

        def respond(self):
            case = state['case']
            count = len(state['requests'])
            state['requests'].append({'range': self.headers.get('Range'), 'path': self.path})
            if case == 'all_failed' or case == 'metadata_404':
                self.send_error(404)
                return
            if case.startswith('metadata'):
                if count == 0:
                    self.send_error(503)
                    return
                body = json.dumps({'tag_name': 'v1.0.0', 'draft': False, 'prerelease': False, 'assets': []}).encode()
                self.send_response(200)
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            if case == 'timeout' and count == 0:
                time.sleep(.9)
                return
            offset = int(self.headers.get('Range', 'bytes=0-').split('=')[1].split('-')[0])
            if case == 'ignore_range' and count == 1:
                offset = 0
            self.send_response(206 if offset else 200)
            if offset:
                start = offset + 1 if case == 'bad_range' and count == 1 else offset
                self.send_header('Content-Range', f'bytes {start}-{len(PAYLOAD)-1}/{len(PAYLOAD)}')
            self.send_header('Content-Length', str(len(PAYLOAD) - offset))
            self.end_headers()
            if case == 'slow' and count == 0:
                time.sleep(1.15)
                self.wfile.write(PAYLOAD[:1024])
                self.wfile.flush()
                time.sleep(.2)
                return
            if case in ('resume', 'ignore_range', 'bad_range') and count == 0:
                self.wfile.write(PAYLOAD[:65536])
                self.wfile.flush()
                self.connection.shutdown(socket.SHUT_RDWR)
                return
            body = b'X' * len(PAYLOAD) if case == 'corrupt' and count == 0 else PAYLOAD[offset:]
            self.wfile.write(body)

    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    harness = work / 'NetworkTests.cs'
    harness.write_text(r'''
using System;using System.Net;using System.IO;using System.Collections.Generic;using Umv.Update;
class NetworkTests {
 static int Main(string[] a) {try {
    Console.OutputEncoding=new System.Text.UTF8Encoding(false);
    Updater.RetryDelay=0;Updater.TestTimeout=a[0]=="timeout"?400:2500;Updater.SlowSeconds=1;
    Updater.TestRequest=url=>(HttpWebRequest)WebRequest.Create(a[1]+"/?source="+Uri.EscapeDataString(url));
    Updater.Progress=(text,percent)=>Console.WriteLine(text);
    if(a[0].StartsWith("metadata")) {Console.WriteLine(Updater.Text(Updater.Check(a[2]),"status"));return 0;}
    var info=new Dictionary<string,object>{{"download_url","https://github.com/"+Updater.Repository+"/releases/download/v1.0.1/test.zip"},{"sha256",a[3]},{"bytes",Int64.Parse(a[4])}};
    Updater.Download(info,Path.Combine(a[2],"download.zip"));return 0;
 }catch(Exception e){Console.WriteLine(e);return 1;}}
}
''', encoding='utf-8-sig')
    csc = Path(os.environ['WINDIR']) / 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
    exe = work / 'NetworkTests.exe'
    subprocess.run([str(csc), '/nologo', '/target:exe', '/define:UPDATER_TEST', '/main:NetworkTests', '/platform:x64',
                    '/r:System.Web.Extensions.dll', '/r:System.Windows.Forms.dll', '/r:System.Drawing.dll',
                    '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll',
                    '/out:' + str(exe), str(ROOT / 'native/updater/Updater.cs'), str(harness)], check=True)
    reports = {}
    try:
        for case in ('timeout', 'resume', 'ignore_range', 'bad_range', 'corrupt', 'slow', 'all_failed', 'metadata_retry', 'metadata_404'):
            folder = work / case
            folder.mkdir()
            (folder / 'umv.exe').write_bytes(b'old installation')
            (folder / 'RELEASE-MANIFEST.json').write_text(json.dumps({'version': '1.0.0', 'files': {'umv.exe': {}}}))
            state.update(case=case, requests=[])
            result = subprocess.run([str(exe), case, f'http://127.0.0.1:{server.server_port}', str(folder), DIGEST, str(len(PAYLOAD))],
                                    capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=35)
            requests = list(state['requests'])
            failed = case in ('all_failed', 'metadata_404')
            assert (result.returncode != 0) == failed, (case, result.stdout)
            assert (folder / 'umv.exe').read_bytes() == b'old installation'
            if not failed and not case.startswith('metadata'):
                assert hashlib.sha256((folder / 'download.zip').read_bytes()).hexdigest() == DIGEST
                assert len(requests) >= 2, case
                assert result.stdout.splitlines()[0].startswith('正在连接下载'), result.stdout
                assert 'source=https%3A%2F%2Fgh-proxy.org' in requests[1]['path'], requests
                if case in ('resume', 'ignore_range', 'bad_range'):
                    assert requests[1]['range'] == 'bytes=65536-', requests
                if case in ('bad_range', 'corrupt'):
                    assert requests[-1]['range'] is None, requests
            if case == 'all_failed':
                assert len(requests) == 6
            if case == 'metadata_404':
                assert len(requests) == 1
            if case == 'metadata_retry':
                assert len(requests) == 2
            reports[case] = {'requests': requests, 'exit_code': result.returncode}
            (folder / 'output.log').write_text(result.stdout, encoding='utf-8')
            print('PASS', case, 'requests=' + str(len(requests)), flush=True)
        (work / 'results.json').write_text(json.dumps(reports, indent=2), encoding='utf-8')
        print('Network fault tests passed:', work)
    finally:
        server.shutdown()
        server.server_close()


if __name__ == '__main__':
    main()
