import io
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

ROOT_DIR = Path(__file__).resolve().parents[2]
TOOLS_DIR = ROOT_DIR / "tools"
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import validate_meta
from validate_meta import main, validate_resources_dir


def _create_resource(
    base_dir: Path,
    resource_name: str,
    meta_xml: str,
    files: dict[str, str] | None = None,
    use_category: bool = True,
) -> Path:
    parent = base_dir / "[gtasa-world]" if use_category else base_dir
    res_dir = parent / resource_name
    res_dir.mkdir(parents=True, exist_ok=True)
    (res_dir / "meta.xml").write_text(meta_xml, encoding="utf-8")
    for rel_path, content in (files or {}).items():
        file_path = res_dir / rel_path
        file_path.parent.mkdir(parents=True, exist_ok=True)
        file_path.write_text(content, encoding="utf-8")
    return res_dir


class ValidateMetaTests(unittest.TestCase):
    def test_valid_resource_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta = """<meta>
    <info author="gtasa" type="script" version="1.0.0" />
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="shared/g_math.lua" type="shared" cache="false" />
    <script src="server/s_main.lua" type="server" />
    <script src="client/c_ui.lua" type="client" cache="false" />
    <export function="getConfig" type="server" />
    <export function="dist2D" type="shared" />
</meta>
"""
            _create_resource(
                base,
                "gtasa_core",
                meta,
                {
                    "shared/g_math.lua": "function dist2D(x1, y1, x2, y2)\n    return 0\nend\n",
                    "server/s_main.lua": "getConfig = function(key)\n    return nil\nend\n",
                    "client/c_ui.lua": "-- client script\n",
                },
            )
            errors = validate_resources_dir(base)
            self.assertEqual(errors, [])

    def test_rejects_dot_in_resource_name(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="server/s_main.lua" type="server" />
</meta>
"""
            _create_resource(base, "gtasa.core", meta, {"server/s_main.lua": "-- ok\n"})
            errors = validate_resources_dir(base)
            self.assertTrue(
                any("gtasa.core" in e and "nao pode conter '.'" in e for e in errors),
                f"Expected dot in resource name error, got: {errors}",
            )

    def test_rejects_malformed_xml(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta = "<meta><oop>false</oop><unclosed></meta>"
            _create_resource(base, "gtasa_badxml", meta, {})
            errors = validate_resources_dir(base)
            self.assertTrue(
                any("XML malformado" in e for e in errors),
                f"Expected malformed XML error, got: {errors}",
            )

    def test_rejects_oop_true_or_missing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta_true = """<meta>
    <oop>true</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="server/s_main.lua" type="server" />
</meta>
"""
            _create_resource(base, "res_true", meta_true, {"server/s_main.lua": "-- ok\n"})
            errors_true = validate_resources_dir(base)
            self.assertTrue(
                any("<oop>" in e and "false" in e for e in errors_true),
                f"Expected <oop> false error, got: {errors_true}",
            )

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta_missing = """<meta>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="server/s_main.lua" type="server" />
</meta>
"""
            _create_resource(base, "res_missing", meta_missing, {"server/s_main.lua": "-- ok\n"})
            errors_missing = validate_resources_dir(base)
            self.assertTrue(
                any("<oop>" in e and "false" in e for e in errors_missing),
                f"Expected <oop> false error, got: {errors_missing}",
            )

    def test_rejects_old_or_invalid_min_mta_version(self) -> None:
        for bad_ver in ("1.5.9-9.00000.0", "1.6.0-9.20000.0", "1.6.0-9.22278.0", "1.6.0", "invalid"):
            with self.subTest(bad_ver=bad_ver):
                with tempfile.TemporaryDirectory() as tmp:
                    base = Path(tmp)
                    meta = f"""<meta>
    <oop>false</oop>
    <min_mta_version both="{bad_ver}" />
    <script src="server/s_main.lua" type="server" />
</meta>
"""
                    _create_resource(base, "gtasa_ver", meta, {"server/s_main.lua": "-- ok\n"})
                    errors = validate_resources_dir(base)
                    self.assertTrue(
                        any("min_mta_version" in e and "1.6.0-9.22279.0" in e for e in errors),
                        f"Expected min_mta_version build error for {bad_ver}, got: {errors}",
                    )

    def test_rejects_invalid_script_type(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="client/c_ui.lua" type="clinet" cache="false" />
</meta>
"""
            _create_resource(base, "gtasa_badtype", meta, {"client/c_ui.lua": "-- c\n"})
            errors = validate_resources_dir(base)
            self.assertTrue(
                any("type invalido" in e and "clinet" in e for e in errors),
                f"Expected invalid script type error for 'clinet', got: {errors}",
            )

    def test_rejects_mixed_client_cache(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta_mixed = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="shared/g_cfg.lua" type="shared" cache="true" />
    <script src="client/c_ui.lua" type="client" cache="false" />
</meta>
"""
            _create_resource(
                base,
                "gtasa_ui",
                meta_mixed,
                {"shared/g_cfg.lua": "-- s\n", "client/c_ui.lua": "-- c\n"},
            )
            errors_mixed = validate_resources_dir(base)
            self.assertTrue(
                any('cache="false"' in e for e in errors_mixed),
                f"Expected cache=\"false\" error, got: {errors_mixed}",
            )

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta_omitted = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="client/c_ui.lua" type="client" />
</meta>
"""
            _create_resource(base, "gtasa_ui2", meta_omitted, {"client/c_ui.lua": "-- c\n"})
            errors_omitted = validate_resources_dir(base)
            self.assertTrue(
                any('cache="false"' in e for e in errors_omitted),
                f"Expected cache=\"false\" error, got: {errors_omitted}",
            )

    def test_rejects_missing_script_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="server/missing.lua" type="server" />
</meta>
"""
            _create_resource(base, "gtasa_missing", meta, {})
            errors = validate_resources_dir(base)
            self.assertTrue(
                any("inexistente" in e and "server/missing.lua" in e for e in errors),
                f"Expected missing script error, got: {errors}",
            )

    def test_rejects_path_traversal_and_absolute_paths(self) -> None:
        bad_srcs = [
            "../outside.lua",
            "server/../../outside.lua",
            "/etc/passwd",
            "\\Windows\\win.ini",
            "C:/Windows/win.ini",
        ]
        for bad_src in bad_srcs:
            with self.subTest(bad_src=bad_src):
                with tempfile.TemporaryDirectory() as tmp:
                    base = Path(tmp)
                    (base / "[gtasa-world]" / "outside.lua").parent.mkdir(parents=True, exist_ok=True)
                    (base / "[gtasa-world]" / "outside.lua").write_text("-- outside\n", encoding="utf-8")
                    meta = f"""<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="{bad_src}" type="server" />
    <file src="{bad_src}" />
</meta>
"""
                    _create_resource(base, "gtasa_trav", meta, {})
                    errors = validate_resources_dir(base)
                    self.assertTrue(
                        any("caminho invalido" in e and bad_src in e for e in errors),
                        f"Expected invalid path / traversal error for {bad_src}, got: {errors}",
                    )

    def test_rejects_case_sensitivity_mismatch(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="SERVER/S_MAIN.LUA" type="server" />
</meta>
"""
            _create_resource(base, "gtasa_case", meta, {"server/s_main.lua": "-- ok\n"})
            errors = validate_resources_dir(base)
            self.assertTrue(
                any("case-sensitivity" in e and "SERVER/S_MAIN.LUA" in e for e in errors),
                f"Expected case-sensitivity error, got: {errors}",
            )

    def test_rejects_runtime_db_and_wal_journal_in_meta(self) -> None:
        cases = [
            ("file", "databases/gtasa_world.db"),
            ("file", "databases/gtasa_world.db3"),
            ("file", "data/state.sqlite"),
            ("file", "data/state.sqlite3"),
            ("file", "logs/out.log"),
            ("file", "databases/gtasa_world.db-journal"),
            ("file", "databases/gtasa_world.db-wal"),
            ("config", "databases/gtasa_world.db-shm"),
            ("config", "databases/STATE.SQLITE3-WAL"),
        ]
        for tag, ext_file in cases:
            with self.subTest(tag=tag, ext_file=ext_file):
                with tempfile.TemporaryDirectory() as tmp:
                    base = Path(tmp)
                    meta = f"""<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <{tag} src="{ext_file}" />
</meta>
"""
                    _create_resource(base, "gtasa_db", meta, {ext_file: "dummy"})
                    errors = validate_resources_dir(base)
                    self.assertTrue(
                        any(("runtime" in e or "banco/log" in e) and ext_file in e for e in errors),
                        f"Expected forbidden runtime file error for <{tag} src='{ext_file}'>, got: {errors}",
                    )

    def test_explicit_nonexistent_resources_dir_returns_exit_1(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            nonexistent = Path(tmp) / "does_not_exist"
            stderr_buf = io.StringIO()
            with redirect_stderr(stderr_buf):
                rc = main(["--resources-dir", str(nonexistent)])
            self.assertEqual(rc, 1)
            self.assertIn("inexistente", stderr_buf.getvalue().lower())

    def test_rejects_false_positive_exports_in_lua(self) -> None:
        negative_cases = {
            "local_function": "local function myExport(a, b)\n    return a\nend\n",
            "predeclared_local_func_stmt": "local myExport\nfunction myExport(a)\n    return a\nend\n",
            "predeclared_local_multi_assign": "local helper, myExport\nmyExport = function(a)\n    return a\nend\n",
            "local_var_assign": "local myExport = function(a)\n    return a\nend\n",
            "table_field": "local tbl = {\n    myExport = function(a)\n        return a\n    end\n}\n",
            "method_def": "local tbl = {}\nfunction tbl.myExport(a) end\nfunction tbl:myExport(a) end\n",
            "inside_block": "if true then\n    function myExport(a) end\nend\n",
            "inside_for_block": "for i=1,2 do function myExport() end end\n",
            "inside_while_block": "while x do function myExport() end end\n",
            "inside_repeat_block": "repeat function myExport() end until true\n",
            "short_string_literal": 'local s1 = "function myExport() end"\nlocal s2 = \'myExport = function() end\'\n',
            "long_string_literal": "local s = [[function myExport() end]]\nlocal s2 = [==[myExport = function() end]==]\n",
            "block_comment_level2": "--[==[\nfunction myExport()\nend\n]==]\n",
            "alias_field_access": "local function helper() end\nmyExport = helper.x\n",
            "alias_call_result": "local function helper() end\nmyExport = helper()\n",
            "alias_binary_or": "local function helper() end\nmyExport = helper or nil\n",
        }
        for name, lua_code in negative_cases.items():
            with self.subTest(case=name):
                with tempfile.TemporaryDirectory() as tmp:
                    base = Path(tmp)
                    meta = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="server/s_main.lua" type="server" />
    <export function="myExport" type="server" />
</meta>
"""
                    _create_resource(base, "gtasa_neg", meta, {"server/s_main.lua": lua_code})
                    errors = validate_resources_dir(base)
                    self.assertTrue(
                        any("Funcao exportada 'myExport'" in e and "nao encontrada" in e for e in errors),
                        f"Case '{name}' should have been rejected as non-global export, got: {errors}",
                    )

    def test_accepts_tricky_valid_exports_in_lua(self) -> None:
        positive_cases = {
            "triple_dash_line_comment_before_func": "---[[\nfunction myExport(a)\n    return a\nend\n--]]\n",
            "global_table_dot": "_G.myExport = function(a)\n    return a\nend\n",
            "global_table_bracket_double": '_G["myExport"] = function(a)\n    return a\nend\n',
            "global_table_bracket_single": "_G['myExport'] = function(a)\n    return a\nend\n",
            "after_escaped_quotes_in_string": 'local s = "escaped \\" quote"\nfunction myExport()\nend\n',
            "pcall_nested_if_before_func": "if not pcall(function() if x then end end) then end\nfunction myExport() end\n",
            "after_for_block": "for i=1,2 do end\nfunction myExport() end\n",
            "after_repeat_block": "repeat local a=1 until a\nfunction myExport() end\n",
            "pure_alias_to_local_func": "local function helper() end\nmyExport = helper\n",
            "pure_alias_followed_by_keyword": "local function helper() end\nmyExport = helper\nfunction other() end\n",
            "pure_alias_followed_by_semicolon": "local function helper() end\nmyExport = helper;\n",
        }
        for name, lua_code in positive_cases.items():
            with self.subTest(case=name):
                with tempfile.TemporaryDirectory() as tmp:
                    base = Path(tmp)
                    meta = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="server/s_main.lua" type="server" />
    <export function="myExport" type="server" />
</meta>
"""
                    _create_resource(base, "gtasa_pos", meta, {"server/s_main.lua": lua_code})
                    errors = validate_resources_dir(base)
                    self.assertEqual(errors, [], f"Case '{name}' should pass, got: {errors}")

    def test_rejects_missing_client_and_shared_exports(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta_client_missing = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="server/s_main.lua" type="server" />
    <script src="client/c_main.lua" type="client" cache="false" />
    <export function="onlyOnServer" type="client" />
</meta>
"""
            _create_resource(
                base,
                "gtasa_exp_client",
                meta_client_missing,
                {
                    "server/s_main.lua": "function onlyOnServer() end\n",
                    "client/c_main.lua": "-- not here\n",
                },
            )
            errors_client = validate_resources_dir(base)
            self.assertTrue(
                any("Funcao exportada 'onlyOnServer' (type='client') nao encontrada" in e for e in errors_client),
                f"Expected missing client export error, got: {errors_client}",
            )

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta_shared_missing = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="server/s_main.lua" type="server" />
    <script src="client/c_main.lua" type="client" cache="false" />
    <export function="halfShared" type="shared" />
</meta>
"""
            _create_resource(
                base,
                "gtasa_exp_shared",
                meta_shared_missing,
                {
                    "server/s_main.lua": "function halfShared() end\n",
                    "client/c_main.lua": "-- missing on client side\n",
                },
            )
            errors_shared = validate_resources_dir(base)
            self.assertTrue(
                any("Funcao exportada 'halfShared' (type='shared') nao encontrada" in e for e in errors_shared),
                f"Expected missing shared export error, got: {errors_shared}",
            )

    def test_missing_default_resources_dir_returns_exit_0_with_warning(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            missing_dir = Path(tmp) / "missing"
            stdout_buf = io.StringIO()
            with mock.patch.object(validate_meta, "DEFAULT_RESOURCES_DIR", missing_dir):
                with redirect_stdout(stdout_buf):
                    rc = main([])
            self.assertEqual(rc, 0)
            output = stdout_buf.getvalue()
            self.assertIn("AVISO", output)
            self.assertIn(str(missing_dir), output)

    def test_rejects_missing_min_mta_version_element(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta = """<meta>
    <oop>false</oop>
    <script src="server/s_main.lua" type="server" />
</meta>
"""
            _create_resource(base, "gtasa_nover", meta, {"server/s_main.lua": "-- ok\n"})
            errors = validate_resources_dir(base)
            self.assertTrue(
                any("min_mta_version" in e and "obrigatorio (encontrado: '')" in e for e in errors),
                f"Expected missing min_mta_version error, got: {errors}",
            )

    def test_accepts_shared_export_in_both_server_and_client_scripts(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="server/s_main.lua" type="server" />
    <script src="client/c_main.lua" type="client" cache="false" />
    <export function="sharedFn" type="shared" />
</meta>
"""
            _create_resource(
                base,
                "gtasa_shared_both",
                meta,
                {
                    "server/s_main.lua": "function sharedFn() end\n",
                    "client/c_main.lua": "function sharedFn() end\n",
                },
            )
            errors = validate_resources_dir(base)
            self.assertEqual(errors, [], f"Expected shared export in both server and client to pass, got: {errors}")

    def test_rejects_forbidden_runtime_extension_in_script_tag(self) -> None:
        for bad_script in ("server/runtime.db", "logs/debug.log"):
            with self.subTest(bad_script=bad_script):
                with tempfile.TemporaryDirectory() as tmp:
                    base = Path(tmp)
                    meta = f"""<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="{bad_script}" type="server" />
</meta>
"""
                    _create_resource(base, "gtasa_badscript", meta, {bad_script: "-- dummy\n"})
                    errors = validate_resources_dir(base)
                    self.assertTrue(
                        any("<script> nao pode referenciar arquivo runtime proibido" in e and bad_script in e for e in errors),
                        f"Expected forbidden runtime extension error for <script src='{bad_script}'>, got: {errors}",
                    )

    def test_valid_map_file_passes_including_scaled_non_collidable_objects(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <script src="server/s_main.lua" type="server" />
    <map src="maps/stunt.map" dimension="0" />
</meta>
"""
            map_xml = """<map version="1.0">
    <object id="ramp_1" model="18450" posX="70.0" posY="2504.0" posZ="15.14" rotX="0.0" rotY="-16.0" rotZ="90.0" scale="1.0" collisions="true" />
    <object id="ring_visual" model="13592" posX="-88.0" posY="2504.0" posZ="42.5" scale="2" collisions="false" />
</map>
"""
            _create_resource(
                base,
                "gtasa_world",
                meta,
                {"server/s_main.lua": "-- ok\n", "maps/stunt.map": map_xml},
            )
            errors = validate_resources_dir(base)
            self.assertEqual(errors, [])

    def test_rejects_malformed_map_xml_and_non_map_root(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <map src="maps/broken.map" dimension="0" />
</meta>
"""
            _create_resource(
                base,
                "gtasa_badmap",
                meta,
                {"maps/broken.map": "<map><object model=\"18450\" posX=\"0\"></map>"},
            )
            errors = validate_resources_dir(base)
            self.assertTrue(
                any("XML malformado" in e and "maps/broken.map" in e for e in errors),
                f"Expected malformed map XML error, got: {errors}",
            )

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            meta = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <map src="maps/wrong_root.map" dimension="0" />
</meta>
"""
            _create_resource(
                base,
                "gtasa_wrongroot",
                meta,
                {"maps/wrong_root.map": "<notmap><object model=\"18450\" posX=\"0\" posY=\"0\" posZ=\"0\" /></notmap>"},
            )
            errors = validate_resources_dir(base)
            self.assertTrue(
                any("raiz <map>" in e and "maps/wrong_root.map" in e for e in errors),
                f"Expected <map> root error, got: {errors}",
            )

    def test_rejects_map_object_with_invalid_model_coords_or_collidable_scale(self) -> None:
        bad_objects = [
            ("missing_model", '<object id="o1" posX="0" posY="0" posZ="10" />', "model"),
            ("non_positive_model", '<object id="o2" model="0" posX="0" posY="0" posZ="10" />', "model"),
            ("invalid_coord", '<object id="o3" model="18450" posX="abc" posY="0" posZ="10" />', "posX"),
            ("missing_posZ", '<object id="o4" model="18450" posX="0" posY="0" />', "posZ"),
            ("non_finite_rot", '<object id="o5" model="18450" posX="0" posY="0" posZ="10" rotY="nan" />', "rotY"),
            ("scaled_with_collisions", '<object id="o6" model="18450" posX="0" posY="0" posZ="10" scale="2" collisions="true" />', "scale"),
            ("scaled_default_collisions", '<object id="o7" model="18450" posX="0" posY="0" posZ="10" scale="1.5" />', "scale"),
        ]
        for case_name, obj_tag, expected_token in bad_objects:
            with self.subTest(case=case_name):
                with tempfile.TemporaryDirectory() as tmp:
                    base = Path(tmp)
                    meta = """<meta>
    <oop>false</oop>
    <min_mta_version both="1.6.0-9.22279.0" />
    <map src="maps/bad_obj.map" dimension="0" />
</meta>
"""
                    _create_resource(
                        base,
                        "gtasa_badobj",
                        meta,
                        {"maps/bad_obj.map": f"<map>{obj_tag}</map>"},
                    )
                    errors = validate_resources_dir(base)
                    self.assertTrue(
                        any("maps/bad_obj.map" in e and expected_token in e for e in errors),
                        f"Case '{case_name}' expected '{expected_token}' error, got: {errors}",
                    )


if __name__ == "__main__":
    unittest.main()
