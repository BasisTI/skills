"""Importação local de Logins. Nunca envia os valores ao socket dos agentes."""

import copy
import datetime
import json
import os
import re
import stat
import tomllib
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import urlsplit

OPTIONAL = ("scope", "expires_at", "owner", "rotated_at")
KEYS = {"arquivo", "formato", "projeto", "nome", "usuario", "senha", "uri", "campos"}


class Problem(Exception):
    """Mensagem segura para o terminal. Não incluir dados das fontes."""


def check(ok, why):
    if not ok:
        raise Problem(why)


def read_file(path, *, manifest=False):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as f:
            info = os.fstat(fd)
            check(
                stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid(),
                "Exige arquivo regular do operador.",
            )
            check(
                not info.st_mode & (0o022 if manifest else 0o077),
                "Manifesto editável por terceiros."
                if manifest
                else "Restrinja a fonte a 0600.",
            )
            raw = f.read(4 * 1024 * 1024 + 1)
            check(len(raw) <= 4 * 1024 * 1024, "Arquivo maior que 4 MiB.")
            return raw.decode("utf-8-sig")
    except (OSError, UnicodeError, ValueError):
        raise Problem(
            "Arquivo ausente, ilegível, link simbólico ou UTF-8 inválido."
        ) from None


def unique_pairs(pairs):
    data = {}
    for key, value in pairs:
        check(key not in data, "Chave duplicada na origem.")
        data[key] = value
    return data


def json_value(data, path):
    # Caminhos simples. Permite selecionar uma inscrição por tópico estável.
    for part in path.split("."):
        match = re.fullmatch(
            r"([a-zA-Z0-9_-]+)(?:\[([a-zA-Z0-9_-]+)=([a-zA-Z0-9_-]+)\])?", part
        )
        check(match, "Caminho JSON inválido.")
        key, attr, wanted = match.groups()
        if isinstance(data, list) and key.isdigit():
            check(int(key) < len(data), "Índice JSON ausente.")
            data = data[int(key)]
        else:
            check(isinstance(data, dict) and key in data, "Propriedade JSON ausente.")
            data = data[key]
        if attr:
            check(isinstance(data, list), "Seletor JSON exige lista.")
            found = [x for x in data if isinstance(x, dict) and x.get(attr) == wanted]
            check(len(found) == 1, "Seleção JSON ausente ou ambígua.")
            data = found[0]
    return data


def parse_source(spec, text):
    fmt = spec["formato"]
    selectors = {k: spec[k] for k in ("usuario", "senha", "uri") if k in spec}
    check(fmt in ("valor", "linhas", "env", "json", "rotulos"), "Formato inválido.")
    if fmt == "valor":
        check(
            not selectors and len(text.splitlines()) == 1,
            "Valor deve conter uma linha, sem seletores.",
        )
        selectors = {"senha": 1}
    check(
        "senha" in selectors and len(set(selectors.values())) == len(selectors),
        "Seletores ausentes ou repetidos.",
    )
    lines = text.splitlines()
    if fmt == "json":
        data = json.loads(text, object_pairs_hook=unique_pairs)
    if fmt in ("env", "rotulos"):
        pairs = []
        for line in lines:
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            key, sep, value = line.partition("=" if fmt == "env" else ":")
            key = key.strip()
            if fmt == "env":
                key = key.removeprefix("export ").strip()
                check(
                    sep and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key),
                    "Atribuição env inválida.",
                )
            if sep and key in selectors.values():
                value = value.strip()
                if value.startswith(("'", '"')):
                    check(
                        len(value) > 1 and value.endswith(value[0]),
                        "Aspas inválidas na fonte.",
                    )
                    value = value[1:-1]
                pairs.append((key, value))
        data = unique_pairs(pairs)
    output = {}
    for key, sel in selectors.items():
        if fmt in ("linhas", "valor"):
            check(
                type(sel) is int and 1 <= sel <= len(lines),
                "Linha ausente ou inválida.",
            )
            value = lines[sel - 1]
        else:
            check(isinstance(sel, str) and sel, "Seletor inválido.")
            value = json_value(data, sel) if fmt == "json" else data.get(sel)
        check(
            isinstance(value, str)
            and value.strip()
            and not any(c in value for c in "\0\r\n"),
            "Campo ausente, vazio ou multilinha.",
        )
        output[key] = value
    if "uri" in output:
        url = urlsplit(output["uri"])
        check(
            url.scheme == "https"
            and url.hostname
            and url.username is None
            and not url.query
            and not url.fragment,
            "URI deve usar HTTPS, sem credenciais, parâmetros ou fragmento.",
        )
    return output


@dataclass(repr=False)
class Entry:
    project: str
    name: str
    path: Path
    spec: dict
    values: dict
    fields: dict

    @property
    def label(self):
        return self.project + "/" + self.name


def make_entry(spec, default, base, vault, pattern):
    check(
        isinstance(spec, dict) and not (spec.keys() - KEYS),
        "Opção de credencial desconhecida.",
    )
    project = vault.project(spec.get("projeto", default))
    name = spec["nome"]
    match = pattern.fullmatch(name)
    check(match and len(name) <= 80, "Nome inválido. Use ambiente-servico-tipo.")
    env, service, kind = match.groups()
    path = Path(spec["arquivo"]).expanduser()
    if not path.is_absolute():
        path = base / path
    fields = {"environment": env, "service": service, "credential_type": kind}
    meta = spec.get("campos", {})
    check(
        isinstance(meta, dict) and set(meta) <= set(OPTIONAL),
        "Campo personalizado desconhecido.",
    )
    for key, val in meta.items():
        check(isinstance(val, str) and val.strip(), "Metadado vazio ou inválido.")
        if key.endswith("_at"):
            check(
                datetime.date.fromisoformat(val).isoformat() == val,
                "Use datas YYYY-MM-DD.",
            )
        fields[key] = val
    values = parse_source(spec, read_file(path))
    check(
        kind not in ("login", "oauth-client") or "usuario" in values,
        "Falta o seletor de usuário.",
    )
    return Entry(project, name, path, spec, values, fields)


def load_manifest(path, vault, pattern):
    try:
        doc = tomllib.loads(read_file(path, manifest=True))
    except tomllib.TOMLDecodeError:
        raise Problem("TOML inválido. Confira a sintaxe do manifesto.") from None
    dest = doc.get("destino", {})
    specs = doc.get("credenciais")
    check(
        set(doc) <= {"destino", "credenciais"}
        and isinstance(dest, dict)
        and set(dest) <= {"projeto", "somente_simulacao"}
        and type(dest.get("somente_simulacao", False)) is bool,
        "Configuração de destino inválida.",
    )
    check(isinstance(specs, list) and specs, "Lista de credenciais vazia ou inválida.")
    entries = {}
    errors = 0
    for number, spec in enumerate(specs, 1):
        try:
            entry = make_entry(spec, dest.get("projeto"), path.parent, vault, pattern)
            check(entry.label not in entries, "Destino repetido no manifesto.")
            entries[entry.label] = entry
        except (
            Problem,
            KeyError,
            ValueError,
            TypeError,
            RuntimeError,
            RecursionError,
        ) as exc:
            errors += 1
            msg = (
                str(exc)
                if isinstance(exc, Problem)
                else "Confira projeto, formato, datas e seletores."
            )
            print(f"ERRO na entrada {number}. {msg}")
    check(not errors, f"{errors} erro(s) locais. Nenhuma gravação.")
    return list(entries.values()), dest.get("somente_simulacao", False)


def get_cid(collections, project):
    ids = [c.get("id") for c in collections if c.get("name") == project]
    check(len(ids) == 1 and ids[0], "Coleção ausente, ambígua ou sem acesso.")
    return ids[0]


def existing(rows, entry, cid, oid):
    matches = [r for r in rows if r["name"].casefold() == entry.name]
    if not matches:
        return None
    check(
        len(matches) == 1 and matches[0]["name"] == entry.name,
        "Nome ambíguo ou diferença de maiúsculas.",
    )
    row = matches[0]
    check(
        row.get("id")
        and row.get("type") == 1
        and row.get("organizationId") == oid
        and row.get("collectionIds") == [cid]
        and not any(row.get(k) for k in ("archivedDate", "deletedDate", "reprompt"))
        and (row.get("login") or {}).get("password"),
        "Exige um Login acessível, exclusivo da coleção e sem nova autenticação.",
    )
    return row


def merge(entry, row, cid, oid):
    item = (
        copy.deepcopy(row)
        if row
        else {
            "type": 1,
            "organizationId": oid,
            "collectionIds": [cid],
            "name": entry.name,
            "login": {},
        }
    )
    diff = []
    login = item["login"]
    for source, target in (("usuario", "username"), ("senha", "password")):
        if source in entry.values and login.get(target) != entry.values[source]:
            login[target] = entry.values[source]
            diff.append(source)
    if "uri" in entry.values:
        uris = login.get("uris") or []
        if not any(u.get("uri") == entry.values["uri"] for u in uris):
            login["uris"] = [*uris, {"uri": entry.values["uri"], "match": None}]
            diff.append("adicionar URI")
    fields = item["fields"] = item.get("fields") or []
    for key in ("environment", "service", "credential_type", *OPTIONAL):
        found = [f for f in fields if f.get("name") == key]
        check(len(found) <= 1, "Campo gerenciado duplicado.")
        if not found:
            fields.append({"name": key, "type": 0, "value": entry.fields.get(key, "")})
            diff.append(key)
        elif key in entry.fields:
            check(found[0].get("type") == 0, "Campo gerenciado não é texto.")
            if found[0].get("value") != entry.fields[key]:
                found[0]["value"] = entry.fields[key]
                diff.append(key)
    return item, diff


def snapshot(vault, entry, cid):
    check(get_cid(vault.collections(), entry.project) == cid, "A coleção mudou.")
    return existing(vault.items(cid), entry, cid, vault.oid)


def write_one(vault, entry, cid, previous):
    check(
        parse_source(entry.spec, read_file(entry.path)) == entry.values,
        "A fonte mudou. Execute o plano novamente.",
    )
    vault.bw("sync")
    current = snapshot(vault, entry, cid)
    check(current == previous, "O destino mudou após a comparação. Refaça o plano.")
    item, _ = merge(entry, current, cid, vault.oid)
    args = ("edit", "item", current["id"]) if current else ("create", "item")
    try:
        result = vault.fetch(*args, payload=item)
        vault.bw("sync")
        saved = snapshot(vault, entry, cid)
        check(
            saved
            and saved["id"] == result["id"]
            and (not current or current["id"] == saved["id"]),
            "ID divergente. Confira o cofre antes de repetir.",
        )
        _, diff = merge(entry, saved, cid, vault.oid)
        check(not diff, "Conteúdo divergente. Confira o cofre antes de repetir.")
        if current:
            check(
                all(
                    (saved.get(k) or None) == (item.get(k) or None)
                    for k in ("notes", "folderId", "favorite", "reprompt")
                )
                and all(
                    (saved["login"].get(k) or None) == (item["login"].get(k) or None)
                    for k in ("username", "totp", "uris", "fido2Credentials")
                )
                and [
                    (
                        f.get("name"),
                        f.get("type"),
                        f.get("value") or "",
                        f.get("linkedId"),
                    )
                    for f in saved["fields"]
                ]
                == [
                    (
                        f.get("name"),
                        f.get("type"),
                        f.get("value") or "",
                        f.get("linkedId"),
                    )
                    for f in item["fields"]
                ],
                "Metadados divergentes após a edição. Revise o item no cofre.",
            )
    except vault.denied_error:
        raise Problem(
            "O cofre recusou a escrita. Confira a permissão Editar itens."
        ) from None
    except Problem:
        raise
    except Exception:  # noqa: BLE001 - não revelar dados do cofre
        raise Problem(
            "Gravação não confirmada. Confira o cofre antes de repetir."
        ) from None


def plan_batch(vault, entries):
    collections = vault.collections()
    cache = {}
    plan = []
    errors = 0
    for entry in entries:
        try:
            cid = get_cid(collections, entry.project)
            if cid not in cache:
                cache[cid] = vault.items(cid)
            previous = existing(cache[cid], entry, cid, vault.oid)
            _, diff = merge(entry, previous, cid, vault.oid)
            action = "CRIAR" if not previous else "CONFLITO" if diff else "IGUAL"
            detail = " (" + ", ".join(diff) + ")" if action == "CONFLITO" else ""
            print(f"{action}  {entry.label}{detail}  ←  {str(entry.path)!r}")
            plan.append((action, entry, cid, previous, diff))
        except Problem as exc:
            errors += 1
            print(f"ERRO  {entry.label}. {exc}")
    check(not errors, f"{errors} erro(s) no plano. Nenhuma gravação.")
    return plan


def execute(vault, entries, dry):
    check(vault.role == "escrita", "Use o perfil de escrita.")
    plan = plan_batch(vault, entries)
    creates = sum(p[0] == "CRIAR" for p in plan)
    conflicts = sum(p[0] == "CONFLITO" for p in plan)
    equal = len(plan) - creates - conflicts
    print(f"Plano — {creates} novos | {equal} iguais | {conflicts} conflitos")
    if dry:
        print("Simulação concluída sem gravação.")
        return
    if creates:
        check(
            input(
                f"Digite criar para incluir os {creates} novos e revisar conflitos (Enter cancela o lote): "
            )
            == "criar",
            "Lote cancelado sem gravação.",
        )
    added = updated = skipped = 0
    try:
        for action, entry, cid, previous, diff in plan:
            if action == "IGUAL":
                continue
            if action == "CONFLITO":
                print(f"CONFLITO  {entry.label} ({', '.join(diff)})")
                if (
                    input(
                        "Digite atualizar para alterar somente este item (Enter mantém o atual): "
                    )
                    != "atualizar"
                ):
                    print("MANTIDO  " + entry.label)
                    skipped += 1
                    continue
            print("Gravando " + entry.label, flush=True)
            write_one(vault, entry, cid, previous)
            if previous:
                updated += 1
            else:
                added += 1
            print("CONFIRMADO  " + entry.label)
    finally:
        remaining = len(plan) - added - updated - equal - skipped
        print(
            f"Resultado — {added} criados | {updated} atualizados | {equal} iguais | {skipped} mantidos | {remaining} pendentes"
        )


def run(vault, args, pattern):
    try:
        entries, restricted = load_manifest(args.manifesto, vault, pattern)
        if args.validar_local:
            for entry in entries:
                print("LOCAL OK  " + entry.label)
            print(f"{len(entries)} entradas validadas sem consultar o cofre.")
            return
        check(
            not restricted or args.dry_run,
            "Manifesto restrito a simulação. Revise os destinos antes de liberar.",
        )
        with vault.session():
            execute(vault, entries, args.dry_run)
    except Problem as exc:
        raise RuntimeError(str(exc)) from None
