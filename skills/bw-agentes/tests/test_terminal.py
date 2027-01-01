"""Terminal isolado e desbloqueio fictício, sem perfil real."""

import json
import os
import pty
import select
import signal
import socket
import sys
import tempfile
import termios
import time
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "bw-agentes"

STUB = """#!/usr/bin/python3 -I
import json, os, sys, termios, time
from pathlib import Path
cmd=sys.argv[1]
if cmd=='config':
    print('https://test.invalid')
elif cmd=='status':
    print(json.dumps(dict(status='unlocked' if os.getenv('BW_SESSION') else 'locked',userEmail='test@example.invalid',userId='a')))
elif cmd=='unlock':
    attr=termios.tcgetattr(0)
    attr[3] &= ~termios.ISIG
    attr[0] &= ~termios.ICRNL
    termios.tcsetattr(0,termios.TCSANOW,attr)
    if Path("cancel").exists():sys.exit(1)
    print('FAKE_KEY')
elif cmd=='list' and sys.argv[2]=='organizations':
    print(json.dumps([dict(name='Teste',id='test',type=2,status=2,enabled=True)]))
elif cmd=='lock':
    Path('locking').touch()
    time.sleep(.15)
    Path('locked').touch()
elif cmd!='sync':
    sys.exit(1)
"""
DRIVER = """
from pathlib import Path
import runpy,sys
g=runpy.run_path(sys.argv[1])['main'].__globals__
root=Path(sys.argv[2])
g.update(ROOT=root,SOCK=root/'test.sock',BW=str(root/'fake'))
sys.argv=['bw-agentes','abrir','--minutos','480']
try:g['main']()
except KeyboardInterrupt:sys.exit(130)
except RuntimeError:sys.exit(1)
"""


class Terminal(unittest.TestCase):
    def exercise(self, action):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            vault = root / "leitura"
            vault.mkdir()
            (vault / "conta.json").write_text(
                json.dumps({"email": "test@example.invalid", "acoes": {}})
            )
            (root / "config.toml").write_text(
                '[bitwarden]\nservidor="https://test.invalid"\norganizacao="Teste"\n'
            )
            (root / "fake").write_text(STUB)
            (root / "fake").chmod(0o700)
            if action == "cancel":
                (vault / "cancel").touch()
            pid, fd = pty.fork()
            if not pid:
                os.execv(
                    sys.executable,
                    ["python3", "-I", "-c", DRIVER, str(SCRIPT), tmp],
                )
            finished = False
            try:
                deadline = time.monotonic() + 4
                out = b""
                acted = False
                while time.monotonic() < deadline:
                    if select.select([fd], [], [], 0.03)[0]:
                        try:
                            out += os.read(fd, 4096)
                        except OSError:
                            pass
                    if not acted and b"Ctrl+C para bloquear" in out:
                        acted = True
                        if action == "term":
                            os.kill(pid, signal.SIGTERM)
                        elif action == "socket":
                            with socket.socket(socket.AF_UNIX) as c:
                                c.connect(str(root / "test.sock"))
                                c.sendall(b"bloquear")
                                c.shutdown(socket.SHUT_WR)
                                self.assertIn(b"Bloqueio solicitado", c.recv(256))
                        else:
                            os.write(fd, b"\x03")
                    if action == "repeat" and (vault / "locking").exists():
                        os.write(fd, b"\x03")
                        action = "done"
                    if os.waitpid(pid, os.WNOHANG)[0]:
                        finished = True
                        break
                self.assertTrue(finished, "O processo não encerrou")
                self.assertNotIn(b"FAKE_KEY", out)
                self.assertFalse((root / "test.sock").exists())
                if action != "cancel":
                    self.assertTrue(acted)
                    self.assertTrue(
                        (vault / "locked").exists(), "Não chamou bw lock até o fim"
                    )
                attr = termios.tcgetattr(fd)
                self.assertTrue(attr[3] & termios.ISIG)
                self.assertTrue(attr[0] & termios.ICRNL)
            finally:
                if not finished:
                    os.kill(pid, signal.SIGKILL)
                    os.waitpid(pid, 0)
                os.close(fd)

    def test_terminal(self):
        for action in ("ctrl-c", "term", "socket", "repeat", "cancel"):
            with self.subTest(action=action):
                self.exercise(action)


if __name__ == "__main__":
    unittest.main()
