"""Protocolo real em diretório isolado, credenciais exclusivas de teste."""

import os
import runpy
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "bw-agentes"
DRIVER = """
import runpy,sys
from pathlib import Path
g=runpy.run_path(sys.argv[1])["main"].__globals__
g.update(ROOT=Path.cwd(),SOCK=Path.cwd()/"test.sock")
sys.argv=sys.argv[1:]
try:g["main"]()
except RuntimeError as e: sys.exit(str(e))
"""
LOGIN = "staging-fila-login"
TOKEN = "infra-catalogo-api-key"


class Run(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / "config.toml").write_text(
            '[padrao]\nbuscar_em=["{projeto}", "compartilhado"]\n'
            '[aliases]\n"acme/portal"="acme-portal"\n'
        )
        (self.root / ".ai-memory.toml").write_text(
            'workspace="acme"\nproject="portal"\n'
        )
        self.g = runpy.run_path(str(SCRIPT))["main"].__globals__
        self.sock = self.root / "test.sock"
        self.g.update(ROOT=self.root, SOCK=self.sock)
        v = self.g["Vault"]("leitura")
        self.vault = v
        v.cfg = {"acoes": {}}
        v.oid = "org"
        v.bw = lambda *a: None
        v.collections = lambda: [
            {"id": "p", "name": "acme-portal"},
            {"id": "s", "name": "compartilhado"},
        ]
        self.rows = {
            "p": [
                {
                    "id": "a",
                    "type": 1,
                    "organizationId": "org",
                    "collectionIds": ["p"],
                    "name": LOGIN,
                    "login": {"username": "SYNTH_USER", "password": "FAKE_VALUE"},
                }
            ],
            "s": [
                {
                    "id": "b",
                    "type": 1,
                    "organizationId": "org",
                    "collectionIds": ["s"],
                    "name": TOKEN,
                    "login": {"password": "OTHER_VALUE"},
                }
            ],
        }
        v.items = self.rows.__getitem__
        self.server = threading.Thread(target=self.g["serve"], args=(v, 1), daemon=True)
        self.server.start()
        for _ in range(100):
            if self.sock.exists():
                break
            time.sleep(0.01)
        self.addCleanup(self.stop)

    def stop(self):
        self.call("bloquear")
        self.server.join(2)
        self.assertFalse(self.server.is_alive())

    def call(self, *args):
        return subprocess.run(
            [sys.executable, "-I", "-c", DRIVER, str(SCRIPT), *args],
            cwd=self.root,
            check=False,
            env=dict(
                os.environ, BW_SESSION="UNRELATED", BITWARDENCLI_APPDATA_DIR="private"
            ),
            capture_output=True,
            input=b"from stdin",
            timeout=5,
        )

    def test_real_cli(self):
        result = self.call(
            "run",
            "--env",
            "USR=" + LOGIN + ".username",
            "--env",
            "PWD_TEST=" + LOGIN,
            "--env",
            "CATALOGO=compartilhado/" + TOKEN + ".password",
            "--",
            sys.executable,
            "-I",
            "-c",
            """
import os,sys,time
assert os.getenv("PWD_TEST")=="FAKE_VALUE"
assert os.getenv("USR")=="SYNTH_USER"
assert os.getenv("CATALOGO")=="OTHER_VALUE"
assert "BW_SESSION" not in os.environ and "BITWARDENCLI_APPDATA_DIR" not in os.environ
assert sys.stdin.read()=="from stdin" and os.path.exists("test.sock")
assert sys.argv[1:] == ["--env","abc xyz"]
os.write(1,b"ok FAKE_")
time.sleep(.05)
os.write(1,b"VALUE! SYNTH_USER")
os.write(2,b"OTHER_VALUE")
sys.exit(17)
""",
            "--env",
            "abc xyz",
        )
        self.assertEqual(result.returncode, 17, result.stderr)
        self.assertEqual(result.stdout, b"ok ***! ***")
        self.assertEqual(result.stderr, b"***")

    def test_explicit_and_fallback(self):
        (self.root / ".ai-memory.toml").unlink()
        for args in [
            ("--projeto", "acme/portal", "--env", "KEY=" + TOKEN),
            ("--env", "KEY=compartilhado/" + TOKEN),
        ]:
            r = self.call("run", *args, "--", "/usr/bin/test", "-S", "test.sock")
            self.assertEqual(r.returncode, 0, r.stderr)

    def test_no_partial_command(self):
        for args in [
            ("--env", "K=" + LOGIN, "--env", "K=" + TOKEN),
            ("--env", "K=" + LOGIN, "--env", "V=production-fila-login"),
            ("--env", "K=" + TOKEN + ".username"),
            ("--env", "K=" + LOGIN + ".notes"),
            ("--env", "BW_SESSION=" + TOKEN),
            ("--env", "K=compartilhado/" + LOGIN),
            ("--env", "K=" + TOKEN, "/usr/bin/true"),
        ]:
            r = self.call("run", *args, "--", "/usr/bin/touch", "executed")
            self.assertNotEqual(r.returncode, 0)
            self.assertFalse((self.root / "executed").exists())
            self.assertNotIn(b"FAKE_VALUE", r.stderr + r.stdout)

    def test_ambiguous_and_locked(self):
        item = self.rows["p"][0]
        for change in ("archivedDate", "reprompt", "deletedDate"):
            item[change] = True
            r = self.call("run", "--env", "K=" + LOGIN, "--", "/usr/bin/true")
            self.assertNotEqual(r.returncode, 0)
            del item[change]
        self.rows["p"].append(item)
        r = self.call("run", "--env", "K=" + LOGIN, "--", "/usr/bin/true")
        self.assertNotEqual(r.returncode, 0)

    def test_discover_commands(self):
        r_list = self.call("listar")
        self.assertEqual(r_list.returncode, 0, r_list.stderr)
        self.assertIn(b"acme-portal/" + LOGIN.encode(), r_list.stdout)
        self.assertIn(b"compartilhado/" + TOKEN.encode(), r_list.stdout)

        r_search = self.call("buscar", "catalogo", "--ambiente", "infra")
        self.assertEqual(r_search.returncode, 0, r_search.stderr)
        self.assertEqual(
            r_search.stdout.strip(), b"compartilhado/" + TOKEN.encode()
        )

        r_ver = self.call("verificar", LOGIN)
        self.assertEqual(r_ver.returncode, 0, r_ver.stderr)
        self.assertEqual(
            r_ver.stdout.strip(),
            b"acme-portal/" + LOGIN.encode() + b" dispon\xc3\xadvel.",
        )

    def test_session_expired(self):
        import json

        req = json.dumps({"run": ["K=" + LOGIN], "projeto": "acme-portal"})
        with self.assertRaisesRegex(RuntimeError, "expirada"):
            self.g["handle"](req, self.vault, 0)
