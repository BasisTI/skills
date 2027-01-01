"""Testes locais, sem acesso a perfis ou servidores reais."""

import contextlib
import copy
import io
import json
import runpy
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "bw-agentes"
NAME = "staging-teste-login"
CONF = """[destino]
projeto = "app-exemplo"
[[credenciais]]
arquivo = "local.txt"
nome = "staging-teste-login"
formato = "linhas"
usuario = 1
senha = 2
"""
TOKEN = "fake-SECRET=abc!"


class ImportTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.g = runpy.run_path(str(SCRIPT))["main"].__globals__
        self.g.update(ROOT=self.root, BW="/nao-existe")
        self.file = self.root / "local.txt"
        self.source("identity-test\n" + TOKEN + "\n")
        self.manifest = self.root / "lote.toml"
        self.manifest.write_text(CONF)
        self.manifest.chmod(0o600)
        (self.root / "config.toml").write_text('[aliases]\n"test/team"="app-exemplo"')
        self.ops = []
        self.rows = []
        self.logged = 0
        self.changestate = None
        self.corrupt = False
        test = self

        @contextlib.contextmanager
        def auth(v):
            test.assertEqual(v.role, "escrita")
            v.oid = "org"
            test.logged += 1
            yield v

        def call(v, *args, payload=None, **kw):
            if args == ("sync",):
                return ""
            if args == ("list", "collections"):
                return json.dumps(
                    [{"id": "c", "name": "app-exemplo", "organizationId": "org"}]
                )
            if args[0:2] == ("list", "items"):
                return json.dumps(test.rows)
            if args[:2] == ("get", "item"):
                return json.dumps(next(r for r in test.rows if r["id"] == args[2]))
            if args[0] in ("edit", "create"):
                test.ops.append(args[0])
                data = copy.deepcopy(payload)
                if args[0] == "edit":
                    i = next(i for i, r in enumerate(test.rows) if r["id"] == args[2])
                    test.assertEqual(data["id"], args[2])
                    test.rows[i] = data
                else:
                    data["id"] = str(len(test.rows) + 1)
                    test.rows.append(data)
                if test.corrupt:
                    data["login"]["password"] = "changed"
                return json.dumps(data)
            raise AssertionError(args[:2])

        self.g["Vault"].bw = call
        self.g["Vault"].session = auth

    def source(self, s):
        self.file.write_text(s)
        self.file.chmod(0o600)

    def invoke(self, *opts, answers=(), fail=False):
        sysargs = ["bw-agentes", "admin", "importar", str(self.manifest), *opts]
        out = io.StringIO()
        responses = iter(answers)

        def prompt(_):
            if self.changestate:
                self.changestate()
            return next(responses)

        with (
            contextlib.redirect_stdout(out),
            contextlib.redirect_stderr(out),
            patch.object(sys, "argv", sysargs),
            patch("builtins.input", side_effect=prompt) as ask,
        ):
            try:
                self.g["main"]()
            except RuntimeError as e:
                if not fail:
                    raise
                print(e)
            else:
                self.assertFalse(fail)
        self.assertEqual(ask.call_count, len(answers))
        output = out.getvalue()
        for secret in [
            TOKEN,
            "identity-test",
            "fake-TOTP",
            "fake-secret2",
            "fake-meta",
        ]:
            self.assertNotIn(secret, output)
        return output

    def create(self):
        self.invoke(answers=["criar"])
        self.assertEqual(self.ops, ["create"])
        self.assertEqual(len(self.rows[0]["fields"]), 7)
        self.assertEqual(self.rows[0]["login"]["password"], TOKEN)

    def test_idempotence(self):
        self.invoke("--validar-local")
        self.assertEqual(self.logged, 0)
        self.assertIn("CRIAR", self.invoke("--dry-run"))
        self.assertFalse(self.ops)
        self.create()
        self.assertIn("IGUAL", self.invoke())
        self.assertEqual(self.ops, ["create"])

    def test_conflict(self):
        self.create()
        row = self.rows[0]
        row["login"].update(
            totp="fake-TOTP", uris=[{"uri": "https://example.org", "match": 1}]
        )
        row["notes"] = "fake-meta"
        row["fields"].append({"type": 1, "name": "custom", "value": "fake-meta"})
        row["fields"][3]["value"] = "manter"
        original = copy.deepcopy(row)
        self.source("identity-test\nfake-secret2\n")
        self.assertIn("CONFLITO", self.invoke("--dry-run"))
        self.invoke(answers=[""])
        self.assertEqual(self.rows[0], original)
        self.invoke(answers=["atualizar"])
        original["login"]["password"] = "fake-secret2"
        self.assertEqual(self.rows[0], original)
        self.invoke()
        self.assertEqual(self.ops, ["create", "edit"])

    def test_mixed_batch(self):
        self.create()
        self.source("identity-test\nfake-secret2")
        self.manifest.write_text(
            CONF
            + CONF[CONF.index("[[credenciais]]") :].replace(
                NAME, "staging-partner-login"
            )
        )
        self.invoke(answers=["criar", ""])
        self.assertEqual(self.rows[0]["login"]["password"], TOKEN)
        self.assertEqual(self.ops, ["create", "create"])
        self.rows[1]["login"]["password"] = TOKEN
        self.invoke(answers=["atualizar", "n"])
        self.assertEqual(self.ops, ["create", "create", "edit"])
        self.assertEqual(self.rows[1]["login"]["password"], TOKEN)

    def test_invalid(self):
        self.file.chmod(0o640)
        self.invoke("--dry-run", fail=True)
        self.source("one")
        self.invoke(fail=True)
        self.file.unlink()
        self.invoke(fail=True)
        self.file.symlink_to(self.manifest)
        self.invoke(fail=True)
        self.file.unlink()
        self.source("ab\ncd")
        self.manifest.write_text(CONF + CONF[CONF.index("[[credenciais]]") :])
        self.invoke(fail=True)
        self.assertFalse(self.ops)
        self.assertEqual(self.logged, 0)

    def test_corruption(self):
        self.corrupt = True
        self.invoke(answers=["criar"], fail=True)
        self.assertEqual(self.ops, ["create"])

    def test_change_after_plan(self):
        self.create()
        self.source("a\nb")
        self.changestate = lambda: self.rows[0].update(notes="novo")
        self.invoke(answers=["atualizar"], fail=True)
        self.assertEqual(self.ops, ["create"])

    def test_guards(self):
        self.create()
        self.rows.append(copy.deepcopy(self.rows[0]))
        self.invoke(fail=True)
        self.rows.pop()
        self.rows[0]["collectionIds"].append("other")
        self.invoke(fail=True)
        self.assertEqual(self.ops, ["create"])

    def test_formats(self):
        for fmt, src, spec in [
            ("env", 'KEY="' + TOKEN + '"\n', 'senha="KEY"'),
            (
                "json",
                json.dumps(
                    {
                        "subscriptions": [
                            {"topic": "z", "value": "wrong"},
                            {"topic": "ok", "value": TOKEN},
                        ]
                    }
                ),
                'senha="subscriptions[topic=ok].value"',
            ),
            ("valor", TOKEN + "\n", ""),
            ("rotulos", "Chave: " + TOKEN, 'senha="Chave"'),
        ]:
            self.source(src)
            self.manifest.write_text(
                CONF.split("formato")[0].replace(NAME, "infra-teste-api-key")
                + f'formato="{fmt}"\n'
                + spec
            )
            self.rows.clear()
            self.ops.clear()
            self.create()
        self.assertEqual(self.logged, 4)

    def test_rotulos(self):
        self.source("URL: a\nChave: " + TOKEN + "\nURL: b")
        self.manifest.write_text(
            CONF.split("formato")[0].replace(NAME, "infra-teste-api-key")
            + 'formato="rotulos"\nsenha="Chave"'
        )
        self.create()
        self.source("Chave: a\nChave: b")
        self.invoke("--validar-local", fail=True)

    def test_filters(self):
        self.source('{"data":[{"topic":"z","secret":"a"},{"topic":"z","secret":"b"}]}')
        self.manifest.write_text(
            CONF.split("formato")[0].replace(NAME, "infra-teste-api-key")
            + 'formato="json"\nsenha="data[topic=z].secret"'
        )
        self.invoke("--dry-run", fail=True)
        self.assertFalse(self.logged)

    def test_uri_fields(self):
        self.source("KEY=" + TOKEN + "\nURL=https://example.org")
        self.manifest.write_text(
            CONF.split("formato")[0].replace(NAME, "infra-teste-api-key")
            + 'formato="env"\nsenha="KEY"\nuri="URL"\n[credenciais.campos]\nexpires_at="2030-01-01"'
        )
        self.create()
        self.assertEqual(self.rows[0]["login"]["uris"][0]["uri"], "https://example.org")
        self.assertIn("IGUAL", self.invoke())
        self.source("KEY=" + TOKEN + "\nURL=https://other.example.org")
        self.invoke(answers=["atualizar"])
        self.assertEqual(len(self.rows[0]["login"]["uris"]), 2)
        self.source("KEY=" + TOKEN + "\nURL=https://example.org?secret=leak")
        self.invoke("--validar-local", fail=True)

    def test_restricted(self):
        self.manifest.write_text(
            CONF.replace("[destino]", "[destino]\nsomente_simulacao=true")
        )
        self.invoke(fail=True)
        self.assertFalse(self.logged)
        self.invoke("--dry-run")
        self.assertFalse(self.ops)

    def test_origin_changes(self):
        self.changestate = lambda: self.source("identity-test\nfake-secret2")
        self.invoke(answers=["criar"], fail=True)
        self.assertFalse(self.ops)

    def test_cancel(self):
        self.invoke(answers=[""], fail=True)
        self.assertFalse(self.ops)

    def test_invalid_destination(self):
        self.manifest.write_text(
            CONF.replace('projeto = "app-exemplo"', 'projeto = "outro"')
        )
        self.invoke(fail=True)
        self.assertFalse(self.ops)


if __name__ == "__main__":
    unittest.main()
