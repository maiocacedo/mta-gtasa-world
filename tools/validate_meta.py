"""Validador de manifestos meta.xml e convencoes MTA:SA 1.6.0."""

from __future__ import annotations

import argparse
import math
import os
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

DEFAULT_RESOURCES_DIR = Path(__file__).resolve().parents[1] / "resources"
FORBIDDEN_RUNTIME_RE = re.compile(
    r"\.(db|db3|sqlite3?|log)(-journal|-wal|-shm)?$", re.IGNORECASE
)
MIN_MTA_VERSION_RE = re.compile(r"^(\d+)\.(\d+)\.(\d+)-(\d+)\.(\d+)(?:\.(\d+))?$")
VALID_SCRIPT_TYPES = ("server", "client", "shared")
ASSET_TAGS = ("file", "config", "map", "html")

LUA_KEYWORDS = {
    "and",
    "break",
    "do",
    "else",
    "elseif",
    "end",
    "false",
    "for",
    "function",
    "if",
    "in",
    "local",
    "nil",
    "not",
    "or",
    "repeat",
    "return",
    "then",
    "true",
    "until",
    "while",
}


def _tokenize_lua51(source: str) -> list[tuple[str, str]]:
    """Tokenizador minimo de Lua 5.1 (trata strings, long strings e comentarios de linha/bloco)."""
    tokens: list[tuple[str, str]] = []
    i = 0
    n = len(source)

    while i < n:
        ch = source[i]

        # Whitespace
        if ch.isspace():
            i += 1
            continue

        # Comentarios: --[=*[ ... ]=*] (bloco) ou --... (linha, incluindo ---[[)
        if ch == "-" and i + 1 < n and source[i + 1] == "-":
            i += 2
            m_block = re.match(r"\[(=*)\[", source[i:])
            if m_block:
                eq = m_block.group(1)
                i += len(m_block.group(0))
                close_seq = f"]{eq}]"
                end_idx = source.find(close_seq, i)
                if end_idx == -1:
                    break
                i = end_idx + len(close_seq)
            else:
                nl_idx = source.find("\n", i)
                if nl_idx == -1:
                    break
                i = nl_idx + 1
            continue

        # Long string [=*[ ... ]=*]
        if ch == "[":
            m_long = re.match(r"\[(=*)\[", source[i:])
            if m_long:
                eq = m_long.group(1)
                start_content = i + len(m_long.group(0))
                close_seq = f"]{eq}]"
                end_idx = source.find(close_seq, start_content)
                if end_idx == -1:
                    tokens.append(("STRING", source[start_content:]))
                    break
                tokens.append(("STRING", source[start_content:end_idx]))
                i = end_idx + len(close_seq)
                continue

        # Short string '...' ou "..." com escapes
        if ch in ('"', "'"):
            quote = ch
            i += 1
            buf: list[str] = []
            while i < n:
                c = source[i]
                if c == "\\":
                    i += 1
                    if i < n:
                        buf.append(source[i])
                        i += 1
                elif c == quote:
                    i += 1
                    break
                else:
                    buf.append(c)
                    i += 1
            tokens.append(("STRING", "".join(buf)))
            continue

        # Identificadores e palavras-chave
        if ch.isalpha() or ch == "_":
            start = i
            i += 1
            while i < n and (source[i].isalnum() or source[i] == "_"):
                i += 1
            tokens.append(("IDENT", source[start:i]))
            continue

        # Numeros
        if ch.isdigit() or (ch == "." and i + 1 < n and source[i + 1].isdigit()):
            m_num = re.match(
                r"(?:0[xX][0-9a-fA-F]+|\d+(?:\.\d*)?(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?)",
                source[i:],
            )
            if m_num:
                tokens.append(("NUMBER", m_num.group(0)))
                i += len(m_num.group(0))
                continue

        # Operadores multi-caractere
        if source.startswith("...", i):
            tokens.append(("PUNCT", "..."))
            i += 3
            continue
        if i + 1 < n and source[i : i + 2] in ("..", "==", "~=", "<=", ">="):
            tokens.append(("PUNCT", source[i : i + 2]))
            i += 2
            continue

        tokens.append(("PUNCT", ch))
        i += 1

    return tokens


def _extract_top_level_global_functions(source: str) -> set[str]:
    """Retorna o conjunto de funcoes globais exportaveis declaradas no nivel 0 em Lua 5.1."""
    tokens = _tokenize_lua51(source)
    total = len(tokens)
    top_level_locals: set[str] = set()
    known_functions: set[str] = set()
    global_functions: set[str] = set()

    block_depth = 0
    brace_depth = 0
    paren_depth = 0
    bracket_depth = 0

    def _tok(idx: int) -> tuple[str, str]:
        if 0 <= idx < total:
            return tokens[idx]
        return ("EOF", "")

    def _is_rhs_function(rhs_idx: int) -> bool:
        t0 = _tok(rhs_idx)
        t1 = _tok(rhs_idx + 1)
        if t0 == ("IDENT", "function") and t1 == ("PUNCT", "("):
            return True
        if t0[0] == "IDENT" and t0[1] in known_functions:
            return (
                t1[0] == "EOF"
                or (t1[0] == "PUNCT" and t1[1] in (";", ",", ")"))
                or (t1[0] == "IDENT" and t1[1] not in ("and", "or"))
            )
        return False

    for idx, (ttype, tval) in enumerate(tokens):
        at_level_zero = (
            block_depth == 0
            and brace_depth == 0
            and paren_depth == 0
            and bracket_depth == 0
        )

        if at_level_zero:
            # 1) Declaracoes `local` no nivel 0: `local function X(` ou `local a, b`
            if ttype == "IDENT" and tval == "local":
                nxt = _tok(idx + 1)
                if nxt == ("IDENT", "function"):
                    fn_tok = _tok(idx + 2)
                    if fn_tok[0] == "IDENT" and fn_tok[1] not in LUA_KEYWORDS:
                        top_level_locals.add(fn_tok[1])
                        known_functions.add(fn_tok[1])
                elif nxt[0] == "IDENT" and nxt[1] not in LUA_KEYWORDS:
                    j = idx + 1
                    names = [nxt[1]]
                    while (
                        _tok(j + 1) == ("PUNCT", ",")
                        and _tok(j + 2)[0] == "IDENT"
                        and _tok(j + 2)[1] not in LUA_KEYWORDS
                    ):
                        j += 2
                        names.append(_tok(j)[1])
                    for lname in names:
                        top_level_locals.add(lname)
                    if _tok(j + 1) == ("PUNCT", "=") and _is_rhs_function(j + 2):
                        known_functions.add(names[0])

            # 2) `function X(` ou `function _G.X(` no nivel 0
            elif ttype == "IDENT" and tval == "function":
                prev = _tok(idx - 1)
                if prev != ("IDENT", "local"):
                    t1 = _tok(idx + 1)
                    t2 = _tok(idx + 2)
                    if (
                        t1[0] == "IDENT"
                        and t1[1] not in LUA_KEYWORDS
                        and t2 == ("PUNCT", "(")
                    ):
                        cand = t1[1]
                        known_functions.add(cand)
                        if cand not in top_level_locals:
                            global_functions.add(cand)
                    elif (
                        t1 == ("IDENT", "_G")
                        and "_G" not in top_level_locals
                        and t2 == ("PUNCT", ".")
                        and _tok(idx + 3)[0] == "IDENT"
                        and _tok(idx + 3)[1] not in LUA_KEYWORDS
                        and _tok(idx + 4) == ("PUNCT", "(")
                    ):
                        global_functions.add(_tok(idx + 3)[1])

            # 3) `_G.X = function(` ou `_G["X"] = function(` / `_G['X'] = function(`
            elif (
                ttype == "IDENT"
                and tval == "_G"
                and "_G" not in top_level_locals
                and _tok(idx - 1) not in (("PUNCT", "."), ("PUNCT", ":"), ("IDENT", "local"))
            ):
                if (
                    _tok(idx + 1) == ("PUNCT", ".")
                    and _tok(idx + 2)[0] == "IDENT"
                    and _tok(idx + 2)[1] not in LUA_KEYWORDS
                    and _tok(idx + 3) == ("PUNCT", "=")
                    and _is_rhs_function(idx + 4)
                ):
                    global_functions.add(_tok(idx + 2)[1])
                elif (
                    _tok(idx + 1) == ("PUNCT", "[")
                    and _tok(idx + 2)[0] == "STRING"
                    and _tok(idx + 3) == ("PUNCT", "]")
                    and _tok(idx + 4) == ("PUNCT", "=")
                    and _is_rhs_function(idx + 5)
                ):
                    global_functions.add(_tok(idx + 2)[1])

            # 4) `X = function(` no nivel 0
            elif (
                ttype == "IDENT"
                and tval not in LUA_KEYWORDS
                and _tok(idx + 1) == ("PUNCT", "=")
                and _tok(idx - 1) not in (("PUNCT", "."), ("PUNCT", ":"), ("IDENT", "local"))
                and _is_rhs_function(idx + 2)
            ):
                known_functions.add(tval)
                if tval not in top_level_locals:
                    global_functions.add(tval)

        # Atualizacao de profundidade de blocos e delimitadores
        if ttype == "IDENT":
            if tval in ("function", "do", "repeat", "if"):
                block_depth += 1
            elif tval in ("end", "until"):
                block_depth = max(0, block_depth - 1)
        elif ttype == "PUNCT":
            if tval == "{":
                brace_depth += 1
            elif tval == "}":
                brace_depth = max(0, brace_depth - 1)
            elif tval == "(":
                paren_depth += 1
            elif tval == ")":
                paren_depth = max(0, paren_depth - 1)
            elif tval == "[":
                bracket_depth += 1
            elif tval == "]":
                bracket_depth = max(0, bracket_depth - 1)

    return global_functions


def _has_global_lua_function(source: str, fn_name: str) -> bool:
    """Verifica se a funcao global fn_name e exportavel no nivel 0 do script Lua 5.1."""
    return fn_name in _extract_top_level_global_functions(source)


def _has_forbidden_extension(src: str) -> bool:
    return bool(FORBIDDEN_RUNTIME_RE.search(src))


def _is_valid_min_mta_version(both_ver: str) -> bool:
    m = MIN_MTA_VERSION_RE.match(both_ver)
    if not m:
        return False
    major, minor, patch, rtype, build, sub = (
        int(m.group(1)),
        int(m.group(2)),
        int(m.group(3)),
        int(m.group(4)),
        int(m.group(5)),
        int(m.group(6) or 0),
    )
    if (major, minor) < (1, 6):
        return False
    if (major, minor) == (1, 6) and build < 22279:
        return False
    return (major, minor, patch, rtype, build, sub) >= (1, 6, 0, 9, 22279, 0)


def _is_unsafe_path(res_dir: Path, src: str) -> bool:
    if src.startswith(("/", "\\")) or re.match(r"^[A-Za-z]:", src):
        return True
    if Path(src).is_absolute():
        return True
    parts = re.split(r"[\\/]+", src)
    if any(p in ("..", "") for p in parts):
        return True
    try:
        resolved_res = res_dir.resolve()
        resolved_target = (res_dir / src).resolve()
        resolved_target.relative_to(resolved_res)
    except (ValueError, OSError):
        return True
    return False


def _has_exact_case_mismatch(res_dir: Path, src: str) -> bool:
    parts = [p for p in re.split(r"[\\/]+", src) if p and p != "."]
    curr = res_dir
    for part in parts:
        if not curr.is_dir():
            return False
        try:
            entries = os.listdir(curr)
        except OSError:
            return False
        if part not in entries:
            if any(e.lower() == part.lower() for e in entries):
                return True
            return False
        curr = curr / part
    return False


def _validate_src_path(
    res_dir: Path,
    res_name: str,
    tag: str,
    src: str,
    errors: list[str],
) -> Path | None:
    if _is_unsafe_path(res_dir, src):
        errors.append(
            f"[{res_name}] <{tag}> com caminho invalido (absoluto ou path traversal): {src}"
        )
        return None

    if _has_exact_case_mismatch(res_dir, src):
        errors.append(
            f"[{res_name}] <{tag}> com divergencia de case-sensitivity no caminho: {src}"
        )
        return None

    target_path = res_dir / src
    if not target_path.is_file():
        if tag == "script":
            errors.append(f"[{res_name}] Arquivo de script inexistente: {src}")
        else:
            errors.append(f"[{res_name}] Arquivo <{tag}> inexistente: {src}")
        return None

    return target_path


def _validate_map_xml(
    map_path: Path,
    res_name: str,
    src: str,
    errors: list[str],
) -> None:
    try:
        tree = ET.parse(map_path)
    except ET.ParseError as exc:
        errors.append(f'[{res_name}] XML malformado em <map src="{src}">: {exc}')
        return

    map_root = tree.getroot()
    if map_root.tag != "map":
        errors.append(
            f'[{res_name}] <map src="{src}"> deve ter elemento raiz <map> (encontrado: <{map_root.tag}>)'
        )
        return

    for idx, obj_elem in enumerate(map_root.findall("object"), start=1):
        obj_id = obj_elem.attrib.get("id") or f"#{idx}"

        raw_model = (obj_elem.attrib.get("model") or "").strip()
        model_ok = False
        if raw_model:
            try:
                model_val = int(raw_model)
                model_ok = model_val > 0
            except ValueError:
                model_ok = False
        if not model_ok:
            errors.append(
                f'[{res_name}] <map src="{src}"> <object id="{obj_id}"> com model invalido ou ausente: \'{raw_model}\' (esperado inteiro > 0)'
            )

        for coord_attr in ("posX", "posY", "posZ"):
            raw_coord = (obj_elem.attrib.get(coord_attr) or "").strip()
            coord_ok = False
            if raw_coord:
                try:
                    cval = float(raw_coord)
                    coord_ok = math.isfinite(cval)
                except ValueError:
                    coord_ok = False
            if not coord_ok:
                errors.append(
                    f'[{res_name}] <map src="{src}"> <object id="{obj_id}"> com {coord_attr} invalido ou ausente: \'{raw_coord}\''
                )

        for rot_attr in ("rotX", "rotY", "rotZ"):
            if rot_attr in obj_elem.attrib:
                raw_rot = (obj_elem.attrib.get(rot_attr) or "").strip()
                rot_ok = False
                if raw_rot:
                    try:
                        rval = float(raw_rot)
                        rot_ok = math.isfinite(rval)
                    except ValueError:
                        rot_ok = False
                if not rot_ok:
                    errors.append(
                        f'[{res_name}] <map src="{src}"> <object id="{obj_id}"> com {rot_attr} invalido: \'{raw_rot}\''
                    )

        if "scale" in obj_elem.attrib:
            raw_scale = (obj_elem.attrib.get("scale") or "").strip()
            scale_val: float | None = None
            if raw_scale:
                try:
                    parsed_scale = float(raw_scale)
                    if math.isfinite(parsed_scale):
                        scale_val = parsed_scale
                except ValueError:
                    scale_val = None
            if scale_val is None:
                errors.append(
                    f'[{res_name}] <map src="{src}"> <object id="{obj_id}"> com scale invalido: \'{raw_scale}\''
                )
            else:
                collisions_attr = (obj_elem.attrib.get("collisions") or "true").strip().lower()
                if collisions_attr != "false" and abs(scale_val - 1.0) > 1e-6:
                    errors.append(
                        f'[{res_name}] <map src="{src}"> <object id="{obj_id}"> com scale=\'{raw_scale}\' e collisions!=\'false\' (scale deve ser 1.0 quando colisao estiver ativa)'
                    )


def validate_resource_dir(res_dir: Path) -> list[str]:
    """Valida um unico diretorio de resource contendo meta.xml."""
    errors: list[str] = []
    res_name = res_dir.name
    meta_path = res_dir / "meta.xml"

    if "." in res_name:
        errors.append(
            f"[{res_name}] Nome de resource invalido: nao pode conter '.' ({res_dir})"
        )

    try:
        tree = ET.parse(meta_path)
    except ET.ParseError as exc:
        errors.append(f"[{res_name}] XML malformado em meta.xml: {exc}")
        return errors

    root = tree.getroot()

    oop_elem = root.find("oop")
    if oop_elem is None or (oop_elem.text or "").strip().lower() != "false":
        errors.append(f"[{res_name}] <oop> deve estar presente com valor 'false'")

    min_ver_elem = root.find("min_mta_version")
    both_ver = (
        min_ver_elem.attrib.get("both", "") if min_ver_elem is not None else ""
    ).strip()
    if min_ver_elem is None or not _is_valid_min_mta_version(both_ver):
        errors.append(
            f"[{res_name}] <min_mta_version both=\">= 1.6.0-9.22279.0\"/> obrigatorio (encontrado: '{both_ver}')"
        )

    scripts_by_side: dict[str, list[str]] = {"server": [], "client": [], "shared": []}

    for script_elem in root.findall("script"):
        src = (script_elem.attrib.get("src") or "").strip()
        raw_type = script_elem.attrib.get("type")
        stype = (raw_type if raw_type is not None else "server").strip().lower()

        if not src:
            errors.append(f"[{res_name}] <script> sem atributo src")
            continue

        if _has_forbidden_extension(src):
            errors.append(
                f"[{res_name}] <script> nao pode referenciar arquivo runtime proibido: {src}"
            )

        if stype not in VALID_SCRIPT_TYPES:
            errors.append(
                f"[{res_name}] <script src=\"{src}\"> com type invalido: '{stype}' (esperado: server, client ou shared)"
            )

        if stype in ("client", "shared"):
            cache_val = (script_elem.attrib.get("cache") or "").strip().lower()
            if cache_val != "false":
                errors.append(
                    f"[{res_name}] <script src=\"{src}\" type=\"{stype}\"> deve declarar cache=\"false\""
                )

        script_path = _validate_src_path(res_dir, res_name, "script", src, errors)
        if script_path is None:
            continue

        if stype in scripts_by_side:
            scripts_by_side[stype].append(
                script_path.read_text(encoding="utf-8", errors="replace")
            )

    for tag in ASSET_TAGS:
        for asset_elem in root.findall(tag):
            src = (asset_elem.attrib.get("src") or "").strip()
            if not src:
                errors.append(f"[{res_name}] <{tag}> sem atributo src")
                continue

            if _has_forbidden_extension(src):
                errors.append(
                    f"[{res_name}] <{tag}> nao pode incluir banco/log de runtime no manifesto: {src}"
                )

            asset_path = _validate_src_path(res_dir, res_name, tag, src, errors)
            if tag == "map" and asset_path is not None:
                _validate_map_xml(asset_path, res_name, src, errors)

    for export_elem in root.findall("export"):
        fn_name = (export_elem.attrib.get("function") or "").strip()
        raw_etype = export_elem.attrib.get("type")
        etype = (raw_etype if raw_etype is not None else "server").strip().lower()

        if not fn_name:
            errors.append(f"[{res_name}] <export> sem atributo function")
            continue

        if etype == "server":
            candidates = scripts_by_side["server"] + scripts_by_side["shared"]
            found = any(_has_global_lua_function(src, fn_name) for src in candidates)
        elif etype == "client":
            candidates = scripts_by_side["client"] + scripts_by_side["shared"]
            found = any(_has_global_lua_function(src, fn_name) for src in candidates)
        elif etype == "shared":
            in_shared = any(
                _has_global_lua_function(src, fn_name)
                for src in scripts_by_side["shared"]
            )
            in_server = any(
                _has_global_lua_function(src, fn_name)
                for src in scripts_by_side["server"]
            )
            in_client = any(
                _has_global_lua_function(src, fn_name)
                for src in scripts_by_side["client"]
            )
            found = in_shared or (in_server and in_client)
        else:
            errors.append(
                f"[{res_name}] <export function=\"{fn_name}\"> com type invalido: {etype}"
            )
            continue

        if not found:
            errors.append(
                f"[{res_name}] Funcao exportada '{fn_name}' (type='{etype}') nao encontrada em scripts do lado correspondente"
            )

    return errors


def validate_resources_dir(base_dir: str | Path) -> list[str]:
    """Varre todos os resources com meta.xml sob base_dir e retorna lista de erros."""
    base_path = Path(base_dir)
    if not base_path.exists():
        return []

    errors: list[str] = []
    for meta_path in sorted(base_path.rglob("meta.xml")):
        errors.extend(validate_resource_dir(meta_path.parent))
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Valida meta.xml e convencoes dos resources MTA:SA 1.6.0."
    )
    parser.add_argument(
        "--resources-dir",
        default=None,
        help="Diretorio raiz dos resources (padrao: <repo>/resources)",
    )
    args = parser.parse_args(argv)

    explicit_dir = args.resources_dir is not None
    target_dir = Path(args.resources_dir) if explicit_dir else DEFAULT_RESOURCES_DIR

    if not target_dir.exists() or not target_dir.is_dir():
        if explicit_dir:
            print(
                f"ERRO: Diretorio de resources inexistente: '{target_dir}'",
                file=sys.stderr,
            )
            return 1
        print(
            f"validate_meta.py: AVISO - diretorio padrao '{target_dir}' ainda nao existe (0 resources validados)."
        )
        return 0

    errors = validate_resources_dir(target_dir)
    if errors:
        for err in errors:
            print(f"ERRO: {err}", file=sys.stderr)
        print(f"Validacao falhou com {len(errors)} erro(s).", file=sys.stderr)
        return 1

    print(f"validate_meta.py: OK (0 erros em '{target_dir}')")
    return 0


if __name__ == "__main__":
    sys.exit(main())
