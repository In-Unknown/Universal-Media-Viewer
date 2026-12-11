"""Build the independent Windows updater using the Windows .NET Framework compiler."""
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / 'build/runtime/umv-updater.exe'


def build():
    compiler = Path(os.environ['WINDIR']) / 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([str(compiler), '/nologo', '/target:winexe', '/optimize+', '/platform:x64',
                    '/r:System.Web.Extensions.dll', '/r:System.Windows.Forms.dll', '/r:System.Drawing.dll',
                    '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll',
                    '/out:' + str(OUTPUT), str(ROOT / 'native/updater/Updater.cs')], check=True)
    return OUTPUT


if __name__ == '__main__':
    print(build())
