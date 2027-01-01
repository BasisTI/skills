"""Exercita o transporte real via stdin com uma CLI fictícia e fontes sintéticas."""

import contextlib
import io
import json
import runpy
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "bw-agentes"
FAKE = """#!/usr/bin/python3 -I
import base64,json,os,sys
from pathlib import Path
assert Path(os.environ['BITWARDENCLI_APPDATA_DIR'])==Path.cwd()
assert Path.cwd().name=='escrita'
assert 'TEST_VALUE' not in str(sys.argv) and 'TEST_VALUE' not in str(os.environ)
cmd=sys.argv[1]
key=os.getenv('BW_SESSION')
item=Path('test.json')
if cmd=='config':
    print("https://vault.example.invalid")
elif cmd=='status':
    print(json.dumps(dict(status='unlocked' if key else 'locked' if Path('locked').exists() else 'unauthenticated',userId='W',userEmail='fake@example.invalid')))
elif cmd in ('login','unlock'):
    with open('sessions','a') as f:print('started',file=f)
    print("TEST_SESSION")
elif cmd=='lock':
    with open('sessions','a') as f:print('locked',file=f)
    Path('locked').touch()
else:
    assert key=='TEST_SESSION'
    if cmd=='sync': sys.exit(0)
    if cmd in ('create','edit'):
        data=json.loads(base64.b64decode(sys.stdin.read()))
        assert data['login']['password'].startswith('TEST_VALUE')
        assert data['collectionIds']==['cid'] and data['organizationId']=='org'
        if cmd=='edit':
            assert sys.argv[2:]==['item','id'] and data['id']=='id'
            if Path('deny').exists():
                print('You do not have permission to edit this item TEST_VALUE', file=sys.stderr)
                sys.exit(1)
        else:
            assert sys.argv[2:]==['item'] and not item.exists()
        data['id']='id'
        item.write_text(json.dumps(data))
        print(json.dumps(data))
    elif sys.argv[2]=='organizations':
        print(json.dumps([dict(name='Teste',id='org',status=2,type=2,enabled=True)]))
    elif sys.argv[2]=='collections':
        print(json.dumps([dict(name='app-exemplo',id='cid',organizationId='org')]))
    elif sys.argv[2]=='items':
        print(json.dumps([json.loads(item.read_text())] if item.exists() else []))
    else:sys.exit(2)
"""


class Integration(unittest.TestCase):
    def test_transport(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            g = runpy.run_path(str(SCRIPT))["main"].__globals__
            g.update(ROOT=root, BW=str(root / "stub"))
            (root / "stub").write_text(FAKE)
            (root / "stub").chmod(0o700)
            (root / "config.toml").write_text(
                '[bitwarden]\norganizacao="Teste"\nservidor="https://vault.example.invalid"\n[aliases]\n'
            )
            manifest = root / "lote.toml"
            manifest.write_text(
                '[[credenciais]]\nprojeto="app-exemplo"\nnome="staging-teste-api-key"\nformato="valor"\narquivo="entrada"\n'
            )
            manifest.chmod(0o600)
            source = root / "entrada"
            source.write_text("TEST_VALUE=abc")
            source.chmod(0o600)
            profile = root / "escrita"
            item = profile / "test.json"

            def run(answers, dry=False, deny=False):
                out = io.StringIO()
                argv = ["bw-agentes", "admin", "importar", str(manifest)]
                if dry:
                    argv.append("--dry-run")
                with (
                    patch.object(sys, "argv", argv),
                    patch("sys.stdin.isatty", return_value=True),
                    patch("builtins.input", side_effect=answers),
                    contextlib.redirect_stdout(out),
                    contextlib.redirect_stderr(out),
                ):
                    if deny:
                        with self.assertRaisesRegex(
                            RuntimeError, "Editar itens"
                        ) as exc:
                            g["main"]()
                        print(exc.exception)
                    else:
                        g["main"]()
                self.assertNotIn("TEST_VALUE", out.getvalue())
                self.assertNotIn("TEST_SESSION", out.getvalue())

            run(["fake@example.invalid"], dry=True)
            self.assertFalse(item.exists())
            run(["criar"])
            source.write_text("TEST_VALUE=xyz")
            run([], dry=True)
            run([""])
            self.assertEqual(
                json.loads(item.read_text())["login"]["password"], "TEST_VALUE=abc"
            )
            (profile / "deny").touch()
            run(["atualizar"], deny=True)
            (profile / "deny").unlink()
            run(["atualizar"])
            self.assertEqual(
                json.loads(item.read_text())["login"]["password"], "TEST_VALUE=xyz"
            )
            run([])
            self.assertEqual(
                (profile / "sessions").read_text().splitlines(),
                ["started", "locked"] * 7,
            )

    def test_trusted_bw_resolution(self):
        import os

        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            untrusted = root / "node_modules" / ".bin"
            untrusted.mkdir(parents=True)
            decoy = untrusted / "bw"
            decoy.write_text("#!/bin/sh\nexit 99\n")
            decoy.chmod(0o700)

            trusted_stub = root / "trusted-bw"
            trusted_stub.write_text("#!/bin/sh\necho trusted-ok\n")
            trusted_stub.chmod(0o700)

            with patch.dict(
                os.environ, {"PATH": f"{untrusted}:{os.environ.get('PATH', '')}"}
            ):
                g = runpy.run_path(str(SCRIPT))["main"].__globals__
                self.assertNotEqual(g["BW"], str(decoy))
                self.assertIn(g["BW"], g["TRUSTED_BW"])

                g.update(ROOT=root, BW=str(decoy))
                (root / "escrita").mkdir(mode=0o700)
                (root / "config.toml").write_text(
                    '[bitwarden]\n'
                    'servidor="https://vault.example.invalid"\n'
                    'organizacao="Teste"\n'
                    f'bw="{trusted_stub}"\n'
                )
                vault = g["Vault"]("escrita")
                self.assertEqual(vault.bw_path(), str(trusted_stub))
                self.assertEqual(vault.bw("status"), "trusted-ok")

                (root / "config.toml").write_text(
                    '[bitwarden]\n'
                    'servidor="https://vault.example.invalid"\n'
                    'organizacao="Teste"\n'
                    'bw="bw"\n'
                )
                vault_rel = g["Vault"]("escrita")
                with self.assertRaisesRegex(RuntimeError, "executável absoluto"):
                    vault_rel.bw_path()


if __name__ == "__main__":
    unittest.main()
