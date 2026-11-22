"""Testes TDD para o extrator tools/extract_nodes.py (IMG v2 e nodes*.dat)."""

from __future__ import annotations

import struct
import tempfile
import unittest
from pathlib import Path

from tools import extract_nodes

SECTOR_SIZE = 2048


def _pack_path_node(
    x: float,
    y: float,
    z: float,
    link_id: int,
    area_id: int,
    node_id: int,
    path_width: int = 16,
    flood_fill: int = 1,
    link_count: int = 0,
    is_water: int = 0,
    is_emergency: int = 0,
    highway_bits: int = 1,
    extra_flags: int = 0,
) -> bytes:
    """Empacota um CPathNode de 28 bytes (<2I3h4H2BI) no formato real do GTA:SA."""
    x_raw = int(round(x * 8.0))
    y_raw = int(round(y * 8.0))
    z_raw = int(round(z * 8.0))
    heuristic = 0x7FFE
    flags = (
        (link_count & 0x0F)
        | ((is_water & 0x01) << 7)
        | ((is_emergency & 0x01) << 8)
        | ((highway_bits & 0x03) << 12)
        | extra_flags
    )
    return struct.pack(
        "<2I3h4H2BI",
        0,
        0,
        x_raw,
        y_raw,
        z_raw,
        heuristic,
        link_id,
        area_id,
        node_id,
        path_width,
        flood_fill,
        flags,
    )


def _build_nodes_dat(
    veh_nodes: list[bytes],
    ped_nodes: list[bytes],
    navi_nodes_count: int,
    links: list[tuple[int, int]],
) -> bytes:
    """Constroi um blob binario nodes*.dat oficial GTA:SA."""
    total_nodes = len(veh_nodes) + len(ped_nodes)
    header = struct.pack(
        "<5I",
        total_nodes,
        len(veh_nodes),
        len(ped_nodes),
        navi_nodes_count,
        len(links),
    )
    body = bytearray(header)
    for node_bytes in veh_nodes:
        assert len(node_bytes) == 28
        body.extend(node_bytes)
    for node_bytes in ped_nodes:
        assert len(node_bytes) == 28
        body.extend(node_bytes)
    # Navi nodes: 14 bytes cada
    body.extend(b"\xAA" * (navi_nodes_count * 14))
    # Links: 4 bytes cada (<2H: target_area_id, target_node_id)
    for target_area, target_node in links:
        body.extend(struct.pack("<2H", target_area, target_node))
    return bytes(body)


def _pack_navi_node(
    x: float,
    y: float,
    target_area: int,
    target_node: int,
    dir_x: int,
    dir_y: int,
    path_width: int = 16,
    lanes_to_target: int = 1,
    lanes_from_target: int = 1,
    tl_dir: int = 0,
    tl_behavior: int = 0,
) -> bytes:
    """Empacota um CNaviNode de 14 bytes (<2h2H2bI) no formato real do GTA:SA."""
    x_raw = int(round(x * 8.0))
    y_raw = int(round(y * 8.0))
    flags = (
        (path_width & 0xFF)
        | ((lanes_to_target & 0x07) << 8)
        | ((lanes_from_target & 0x07) << 11)
        | ((tl_dir & 0x01) << 14)
        | ((tl_behavior & 0x03) << 16)
    )
    return struct.pack(
        "<2h2H2bI",
        x_raw,
        y_raw,
        target_area,
        target_node,
        dir_x,
        dir_y,
        flags,
    )


def _build_full_nodes_dat(
    veh_nodes: list[bytes],
    ped_nodes: list[bytes],
    navi_nodes: list[bytes],
    links: list[tuple[int, int]],
    navi_links: list[tuple[int, int]],
) -> bytes:
    """Constroi um blob binario nodes*.dat completo com CNaviNode[], padding 768B e NaviLinks[]."""
    total_nodes = len(veh_nodes) + len(ped_nodes)
    assert len(links) == len(navi_links)
    header = struct.pack(
        "<5I",
        total_nodes,
        len(veh_nodes),
        len(ped_nodes),
        len(navi_nodes),
        len(links),
    )
    body = bytearray(header)
    for node_bytes in veh_nodes:
        assert len(node_bytes) == 28
        body.extend(node_bytes)
    for node_bytes in ped_nodes:
        assert len(node_bytes) == 28
        body.extend(node_bytes)
    for navi_bytes in navi_nodes:
        assert len(navi_bytes) == 14
        body.extend(navi_bytes)
    for target_area, target_node in links:
        body.extend(struct.pack("<2H", target_area, target_node))
    # 768 bytes de Padding 1 (192 * 0xFFFF0000)
    body.extend(struct.pack("<I", 0xFFFF0000) * 192)
    # NaviLinks: 2 bytes (<H) cada: bits 0..9 = navi_node_id, bits 10..15 = navi_area_id
    for navi_area, navi_node_id in navi_links:
        addr = ((navi_area & 0x3F) << 10) | (navi_node_id & 0x3FF)
        body.extend(struct.pack("<H", addr))
    # LinkLengths (1B * L) + Padding 2 (192B) + PathIntersectionFlags (1B * L) + Padding 3 (192B)
    body.extend(b"\x10" * len(links))
    body.extend(b"\x00" * 192)
    body.extend(b"\x00" * len(links))
    body.extend(b"\x00" * 192)
    return bytes(body)


def _build_img_v2(
    entries: list[tuple[str, bytes]],
    magic: bytes = b"VER2",
    use_size_in_archive_only: bool = False,
) -> bytes:
    """Constroi um arquivo gta3.img sintetico com setores de 2048 bytes."""
    header = bytearray(struct.pack("<4sI", magic, len(entries)))
    dir_bytes_len = 8 + len(entries) * 32
    current_sector = (dir_bytes_len + SECTOR_SIZE - 1) // SECTOR_SIZE
    if current_sector < 1:
        current_sector = 1

    dir_entries = bytearray()
    payloads: list[tuple[int, bytes]] = []

    for name, data in entries:
        sectors = max(1, (len(data) + SECTOR_SIZE - 1) // SECTOR_SIZE)
        raw_name = name.encode("ascii")[:23].ljust(24, b"\x00")
        if use_size_in_archive_only:
            streaming_size = 0
            size_in_archive = sectors
        else:
            streaming_size = sectors
            size_in_archive = sectors
        dir_entries.extend(
            struct.pack(
                "<IHH24s",
                current_sector,
                streaming_size,
                size_in_archive,
                raw_name,
            )
        )
        padded = data.ljust(sectors * SECTOR_SIZE, b"\x00")
        payloads.append((current_sector, padded))
        current_sector += sectors

    img = bytearray((current_sector) * SECTOR_SIZE)
    img[0:8] = header
    img[8 : 8 + len(dir_entries)] = dir_entries
    for sector_offset, padded_data in payloads:
        start = sector_offset * SECTOR_SIZE
        img[start : start + len(padded_data)] = padded_data
    return bytes(img)


class TestExtractNodes(unittest.TestCase):
    """Suite de testes do extrator IMG v2 / nodes*.dat."""

    def test_extract_from_synthetic_img_v2_filters_boats_and_broken_links(self) -> None:
        # Area 0 (>16 nos de veiculo no formato real do GTA:SA: flood_fill >= 1,
        # bit 7 = barco apenas em V, bit 8 = emergencia, bits 12..13 = rodovia):
        # - veh node 0: carro normal em Grove Street (2495.25, -1688.50, 13.50), flood_fill=1
        #   links (indice 0, count 4):
        #     -> (0, 1) valido (carro)
        #     -> (0, 2) barco (bit 7 = 1 -> deve ser filtrado!)
        #     -> (0, 99) inexistente (deve ser descartado!)
        #     -> (0, 1) duplicado (deve ser deduplicado!)
        # - veh node 1: carro normal em (2510.00, -1688.50, 13.50), flood_fill=2 (DEVE sobreviver!),
        #   emergencia=1 (bit 8), path_width=48 (avenida -> speed=2)
        #   links (indice 4, count 2):
        #     -> (0, 0) valido
        #     -> (0, 1) auto-loop (deve ser removido!)
        # - veh node 2: barco (is_water=1 no bit 7, flood_fill=2) -> filtrado!
        # - veh nodes 10..25: 16 nos terrestres extras (total > 16 nos V)
        # - ped node 3: pedestre com flood_fill=1 (DEVE sobreviver!)
        #   links (indice 6, count 2):
        #     -> (0, 4) valido (pedestre)
        #     -> (0, 0) aponta para no de veiculo (conjuntos disjuntos V vs P -> descartado!)
        # - ped node 4: pedestre com flood_fill=2 e bit 7=1 (DEVE sobreviver em P!)
        #   links (indice 8, count 1):
        #     -> (0, 3) valido (pedestre)
        v0 = _pack_path_node(
            2495.25, -1688.50, 13.50,
            link_id=0, area_id=0, node_id=0,
            path_width=32, flood_fill=1, link_count=4,
            is_water=0, is_emergency=0, highway_bits=1,
        )
        v1 = _pack_path_node(
            2510.00, -1688.50, 13.50,
            link_id=4, area_id=0, node_id=1,
            path_width=48, flood_fill=2, link_count=2,
            is_water=0, is_emergency=1, highway_bits=1,
        )
        v2_boat = _pack_path_node(
            2600.00, -2000.00, 0.00,
            link_id=6, area_id=0, node_id=2,
            path_width=16, flood_fill=2, link_count=0,
            is_water=1, is_emergency=0, highway_bits=1,
        )
        extra_veh = [
            _pack_path_node(
                2200.0 + idx * 10.0, -1600.0, 13.50,
                link_id=0, area_id=0, node_id=10 + idx,
                path_width=16, flood_fill=1 + (idx % 3), link_count=0,
                is_water=0, is_emergency=0, highway_bits=1,
            )
            for idx in range(16)
        ]
        p3 = _pack_path_node(
            2495.00, -1685.00, 13.50,
            link_id=6, area_id=0, node_id=3,
            path_width=8, flood_fill=1, link_count=2,
            is_water=0, is_emergency=0, highway_bits=0,
        )
        p4 = _pack_path_node(
            2505.00, -1685.00, 13.50,
            link_id=8, area_id=0, node_id=4,
            path_width=8, flood_fill=2, link_count=1,
            is_water=1, is_emergency=1, highway_bits=0,
        )
        links_area0 = [
            (0, 1),   # idx 0: v0 -> v1
            (0, 2),   # idx 1: v0 -> v2_boat (filtrado)
            (0, 99),  # idx 2: v0 -> inexistente (filtrado)
            (0, 1),   # idx 3: v0 -> v1 duplicado
            (0, 0),   # idx 4: v1 -> v0
            (0, 1),   # idx 5: v1 -> v1 auto-loop
            (0, 4),   # idx 6: p3 -> p4
            (0, 0),   # idx 7: p3 -> v0 (tipo diferente)
            (0, 3),   # idx 8: p4 -> p3
        ]
        nodes0_blob = _build_nodes_dat(
            veh_nodes=[v0, v1, v2_boat, *extra_veh],
            ped_nodes=[p3, p4],
            navi_nodes_count=3,
            links=links_area0,
        )

        # Area 1 (case-insensitive NODES1.DAT) com link cross-area para (0, 1)
        v1_0 = _pack_path_node(
            2530.00, -1688.50, 13.50,
            link_id=0, area_id=1, node_id=0,
            path_width=16, flood_fill=1, link_count=1,
            is_water=0, is_emergency=0, highway_bits=2,
        )
        nodes1_blob = _build_nodes_dat(
            veh_nodes=[v1_0],
            ped_nodes=[],
            navi_nodes_count=1,
            links=[(0, 1)],
        )

        img_bytes = _build_img_v2(
            [
                ("dummy.dff", b"DUMMY_DATA"),
                ("nodes0.dat", nodes0_blob),
                ("NODES1.DAT", nodes1_blob),
            ],
            use_size_in_archive_only=True,
        )

        with tempfile.TemporaryDirectory() as tmpdir:
            img_path = Path(tmpdir) / "gta3.img"
            out_path = Path(tmpdir) / "nav_graph.dat"
            img_path.write_bytes(img_bytes)

            stats = extract_nodes.extract_from_img(img_path, out_path)
            self.assertTrue(out_path.is_file())
            self.assertEqual(stats["vehicle_nodes"], 19)
            self.assertEqual(stats["ped_nodes"], 2)

            lines = [
                line.strip()
                for line in out_path.read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
            self.assertEqual(lines[0], "GTASANAV 1")

            parsed: dict[tuple[str, int], dict[str, object]] = {}
            for line in lines[1:]:
                parts = line.split(",")
                self.assertEqual(len(parts), 9)
                kind = parts[0]
                nid = int(parts[1])
                x = float(parts[2])
                y = float(parts[3])
                z = float(parts[4])
                lanes = int(parts[5])
                speed = int(parts[6])
                flags = int(parts[7])
                nbrs = [int(tok) for tok in parts[8].split(";") if tok]
                parsed[(kind, nid)] = {
                    "x": x,
                    "y": y,
                    "z": z,
                    "lanes": lanes,
                    "speed": speed,
                    "flags": flags,
                    "neighbors": nbrs,
                }

            # Barco (id=2, bit 7=1) NAO pode existir
            self.assertNotIn(("V", 2), parsed)

            # V0 (id=0) deve ligar apenas a V1 (id=1), sem duplicatas e sem barco/99
            self.assertIn(("V", 0), parsed)
            self.assertAlmostEqual(float(parsed[("V", 0)]["x"]), 2495.25, places=2)
            self.assertAlmostEqual(float(parsed[("V", 0)]["y"]), -1688.50, places=2)
            self.assertAlmostEqual(float(parsed[("V", 0)]["z"]), 13.50, places=2)
            self.assertEqual(parsed[("V", 0)]["speed"], 1)
            self.assertEqual(parsed[("V", 0)]["flags"], 0)
            self.assertEqual(parsed[("V", 0)]["neighbors"], [1])

            # V1 (id=1, flood_fill=2, bit 8=1, path_width=48) sobrevive e liga a V0 e V(1,0)
            area1_node0_id = (1 << 16) | 0
            self.assertIn(("V", 1), parsed)
            self.assertEqual(parsed[("V", 1)]["speed"], 2)
            self.assertEqual(parsed[("V", 1)]["flags"], 1)
            self.assertEqual(sorted(parsed[("V", 1)]["neighbors"]), [0, area1_node0_id])

            # V(1,0) com highway_bits=2 (bit 13 = rodovia) -> speed == 3
            self.assertIn(("V", area1_node0_id), parsed)
            self.assertEqual(parsed[("V", area1_node0_id)]["speed"], 3)

            # P3 (flood_fill=1) e P4 (flood_fill=2, bit 7=1, bit 8=1) sobrevivem e ligam entre si
            self.assertIn(("P", 3), parsed)
            self.assertIn(("P", 4), parsed)
            self.assertEqual(parsed[("P", 3)]["speed"], 1)
            self.assertEqual(parsed[("P", 3)]["flags"], 0)
            self.assertEqual(parsed[("P", 4)]["speed"], 1)
            self.assertEqual(parsed[("P", 4)]["flags"], 1)
            self.assertEqual(parsed[("P", 3)]["neighbors"], [4])
            self.assertEqual(parsed[("P", 4)]["neighbors"], [3])

    def test_ped_node_with_flood_fill_1_and_veh_with_flood_fill_2_survive_small_and_large(self) -> None:
        # Garante decodificacao unica (sem heuristica >16 nos):
        # - Em arquivo pequeno (2 nos V, 2 nos P): P com flood_fill=1 sobrevive,
        #   V com flood_fill=2 e bit 7=0 sobrevive, V com bit 7=1 e descartado,
        #   emergencia vem estritamente do bit 8.
        v_ff1 = _pack_path_node(
            100.0, 200.0, 10.0,
            link_id=0, area_id=0, node_id=0,
            path_width=16, flood_fill=1, link_count=0,
            is_water=0, is_emergency=0, highway_bits=1,
        )
        v_ff2_land = _pack_path_node(
            110.0, 200.0, 10.0,
            link_id=0, area_id=0, node_id=1,
            path_width=16, flood_fill=2, link_count=0,
            is_water=0, is_emergency=1, highway_bits=1,
        )
        v_water = _pack_path_node(
            120.0, 200.0, 0.0,
            link_id=0, area_id=0, node_id=2,
            path_width=16, flood_fill=1, link_count=0,
            is_water=1, is_emergency=0, highway_bits=1,
        )
        p_ff1 = _pack_path_node(
            100.0, 205.0, 10.0,
            link_id=0, area_id=0, node_id=3,
            path_width=8, flood_fill=1, link_count=0,
            is_water=1, is_emergency=0, highway_bits=0,
        )
        p_ff2 = _pack_path_node(
            110.0, 205.0, 10.0,
            link_id=0, area_id=0, node_id=4,
            path_width=8, flood_fill=2, link_count=0,
            is_water=0, is_emergency=1, highway_bits=0,
        )
        blob = _build_nodes_dat([v_ff1, v_ff2_land, v_water], [p_ff1, p_ff2], 0, [])
        img_bytes = _build_img_v2([("nodes0.dat", blob)])

        with tempfile.TemporaryDirectory() as tmpdir:
            img_path = Path(tmpdir) / "gta3.img"
            out_path = Path(tmpdir) / "nav_graph.dat"
            img_path.write_bytes(img_bytes)

            stats = extract_nodes.extract_from_img(img_path, out_path)
            self.assertEqual(stats["vehicle_nodes"], 2)
            self.assertEqual(stats["ped_nodes"], 2)

            rows = {}
            for line in out_path.read_text(encoding="utf-8").splitlines()[1:]:
                parts = line.split(",")
                rows[(parts[0], int(parts[1]))] = parts

            self.assertIn(("V", 0), rows)
            self.assertIn(("V", 1), rows)
            self.assertNotIn(("V", 2), rows)
            self.assertIn(("P", 3), rows)
            self.assertIn(("P", 4), rows)
            # Emergencia lida do bit 8 (e nao do bit 7!)
            self.assertEqual(int(rows[("V", 0)][7]), 0)
            self.assertEqual(int(rows[("V", 1)][7]), 1)
            self.assertEqual(int(rows[("P", 3)][7]), 0)
            self.assertEqual(int(rows[("P", 4)][7]), 1)

    def test_speed_derivation_from_highway_bits_and_path_width(self) -> None:
        # Bits 14..15 = 0 em todos os nos reais; speed deve vir de bits 12..13 + path_width
        v_urban_hw0 = _pack_path_node(
            10.0, 10.0, 5.0, link_id=0, area_id=0, node_id=0,
            path_width=0, flood_fill=1, highway_bits=0,
        )
        v_urban_hw1 = _pack_path_node(
            20.0, 10.0, 5.0, link_id=0, area_id=0, node_id=1,
            path_width=16, flood_fill=1, highway_bits=1,
        )
        v_avenue_wide = _pack_path_node(
            30.0, 10.0, 5.0, link_id=0, area_id=0, node_id=2,
            path_width=48, flood_fill=1, highway_bits=1,
        )
        v_highway_bit13 = _pack_path_node(
            40.0, 10.0, 5.0, link_id=0, area_id=0, node_id=3,
            path_width=0, flood_fill=1, highway_bits=2,
        )
        v_highway_both = _pack_path_node(
            50.0, 10.0, 5.0, link_id=0, area_id=0, node_id=4,
            path_width=0, flood_fill=1, highway_bits=3,
        )
        p_default = _pack_path_node(
            10.0, 15.0, 5.0, link_id=0, area_id=0, node_id=5,
            path_width=0, flood_fill=5, highway_bits=0,
        )
        p_hw_flag = _pack_path_node(
            20.0, 15.0, 5.0, link_id=0, area_id=0, node_id=6,
            path_width=48, flood_fill=5, highway_bits=2,
        )
        blob = _build_nodes_dat(
            [v_urban_hw0, v_urban_hw1, v_avenue_wide, v_highway_bit13, v_highway_both],
            [p_default, p_hw_flag],
            0,
            [],
        )
        img_bytes = _build_img_v2([("nodes0.dat", blob)])

        with tempfile.TemporaryDirectory() as tmpdir:
            img_path = Path(tmpdir) / "gta3.img"
            out_path = Path(tmpdir) / "nav_graph.dat"
            img_path.write_bytes(img_bytes)

            extract_nodes.extract_from_img(img_path, out_path)
            speeds: dict[tuple[str, int], int] = {}
            for line in out_path.read_text(encoding="utf-8").splitlines()[1:]:
                parts = line.split(",")
                speeds[(parts[0], int(parts[1]))] = int(parts[6])

            self.assertEqual(speeds[("V", 0)], 1)
            self.assertEqual(speeds[("V", 1)], 1)
            self.assertEqual(speeds[("V", 2)], 2)
            self.assertEqual(speeds[("V", 3)], 3)
            self.assertEqual(speeds[("V", 4)], 3)
            self.assertEqual(speeds[("P", 5)], 1)
            self.assertEqual(speeds[("P", 6)], 1)

    def test_truncated_img_huge_entry_count_raises_value_error_and_cli_exits_1(self) -> None:
        # entry_count gigantesco (0xFFFFFFFF -> exigiria ~137 GB) em arquivo de 16 bytes
        corrupt_img = struct.pack("<4sI", b"VER2", 0xFFFFFFFF) + (b"\x00" * 8)
        with tempfile.TemporaryDirectory() as tmpdir:
            bad_img = Path(tmpdir) / "huge_count.img"
            out_path = Path(tmpdir) / "out.dat"
            bad_img.write_bytes(corrupt_img)

            with self.assertRaises(ValueError) as ctx:
                extract_nodes.extract_from_img(bad_img, out_path)
            self.assertIn("entry_count", str(ctx.exception))

            exit_code = extract_nodes.main(
                ["--img", str(bad_img), "--output", str(out_path)]
            )
            self.assertEqual(exit_code, 1)

    def test_truncated_img_entry_bounds_raises_value_error_and_cli_exits_1(self) -> None:
        # Entrada aponta para offset_sectors=10, streaming_size=5 em arquivo de apenas 1 setor (2048 B)
        header = struct.pack("<4sI", b"VER2", 1)
        raw_name = b"nodes0.dat".ljust(24, b"\x00")
        entry = struct.pack("<IHH24s", 10, 5, 5, raw_name)
        truncated_img = (header + entry).ljust(SECTOR_SIZE, b"\x00")

        with tempfile.TemporaryDirectory() as tmpdir:
            bad_img = Path(tmpdir) / "truncated_entry.img"
            out_path = Path(tmpdir) / "out.dat"
            bad_img.write_bytes(truncated_img)

            with self.assertRaises(ValueError) as ctx:
                extract_nodes.extract_from_img(bad_img, out_path)
            self.assertIn("limites", str(ctx.exception))

            exit_code = extract_nodes.main(
                ["--img", str(bad_img), "--output", str(out_path)]
            )
            self.assertEqual(exit_code, 1)

    def test_missing_img_raises_clear_error_and_cli_exits_1(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            missing_img = Path(tmpdir) / "nonexistent_gta3.img"
            out_path = Path(tmpdir) / "out.dat"

            with self.assertRaises(FileNotFoundError):
                extract_nodes.extract_from_img(missing_img, out_path)

            exit_code = extract_nodes.main(
                ["--img", str(missing_img), "--output", str(out_path)]
            )
            self.assertEqual(exit_code, 1)

    def test_invalid_magic_ver1_raises_clear_error_and_cli_exits_1(self) -> None:
        bad_img_bytes = _build_img_v2([], magic=b"VER1")
        with tempfile.TemporaryDirectory() as tmpdir:
            bad_img = Path(tmpdir) / "gta3.img"
            out_path = Path(tmpdir) / "out.dat"
            bad_img.write_bytes(bad_img_bytes)

            with self.assertRaises(ValueError) as ctx:
                extract_nodes.extract_from_img(bad_img, out_path)
            self.assertIn("VER2", str(ctx.exception))

            exit_code = extract_nodes.main(
                ["--img", str(bad_img), "--output", str(out_path)]
            )
            self.assertEqual(exit_code, 1)

    def test_cli_gta_dir_locates_models_gta3_img(self) -> None:
        v0 = _pack_path_node(
            2495.0, -1688.0, 13.5,
            link_id=0, area_id=0, node_id=0,
            path_width=16, flood_fill=1, link_count=0,
        )
        nodes0_blob = _build_nodes_dat([v0], [], 0, [])
        img_bytes = _build_img_v2([("nodes0.dat", nodes0_blob)])

        with tempfile.TemporaryDirectory() as tmpdir:
            models_dir = Path(tmpdir) / "models"
            models_dir.mkdir(parents=True, exist_ok=True)
            (models_dir / "gta3.img").write_bytes(img_bytes)
            out_path = Path(tmpdir) / "nav_graph.dat"

            exit_code = extract_nodes.main(
                ["--gta-dir", str(tmpdir), "--output", str(out_path)]
            )
            self.assertEqual(exit_code, 0)
            self.assertTrue(out_path.is_file())
            content = out_path.read_text(encoding="utf-8")
            self.assertTrue(content.startswith("GTASANAV 1\n"))

    def test_cnavinode_directed_one_way_two_way_and_traffic_lights(self) -> None:
        # Triangulo V0(0,0) -> V1(0,100) -> V2(100,100) <-> V0(0,0):
        # 1) Segmento {V0, V1}: mao unica V0 -> V1 (target=V1, dir=(0,100),
        #    lanes_to=2, lanes_from=0, tl_dir=1, tl_behavior=1 [N-S em V1])
        #    => V0 emite 1:2:1:1; V1 NAO emite aresta para V0.
        # 2) Segmento {V1, V2}: mao unica V1 -> V2 codificada invertida no CNaviNode
        #    (target=V1, dir=(-100,0), lanes_to=0, lanes_from=3, tl_dir=0, tl_behavior=2 [E-W em V2])
        #    => V1 emite 2:3:1:2; V2 NAO emite aresta para V1.
        # 3) Segmento {V2, V0}: mao dupla V2 <-> V0 (target=V0, dir=(-71,-71),
        #    lanes_to=1, lanes_from=1, tl_dir=1, tl_behavior=1 [semaforo so em V2->V0])
        #    => V2 emite 0:1:0:1 e V0 emite 2:1:0:0.
        v0 = _pack_path_node(
            0.0, 0.0, 10.0, link_id=0, area_id=0, node_id=0, path_width=32, link_count=2
        )
        v1 = _pack_path_node(
            0.0, 100.0, 10.0, link_id=2, area_id=0, node_id=1, path_width=32, link_count=2
        )
        v2 = _pack_path_node(
            100.0, 100.0, 10.0, link_id=4, area_id=0, node_id=2, path_width=32, link_count=2
        )
        p0 = _pack_path_node(
            5.0, 5.0, 10.0, link_id=6, area_id=0, node_id=10, path_width=8, link_count=1
        )
        p1 = _pack_path_node(
            5.0, 25.0, 10.0, link_id=7, area_id=0, node_id=11, path_width=8, link_count=1
        )

        navi0_v0_v1 = _pack_navi_node(
            0.0, 50.0, target_area=0, target_node=1, dir_x=0, dir_y=100,
            lanes_to_target=2, lanes_from_target=0, tl_dir=1, tl_behavior=1,
        )
        navi1_v1_v2 = _pack_navi_node(
            50.0, 100.0, target_area=0, target_node=1, dir_x=-100, dir_y=0,
            lanes_to_target=0, lanes_from_target=3, tl_dir=0, tl_behavior=2,
        )
        navi2_v2_v0 = _pack_navi_node(
            50.0, 50.0, target_area=0, target_node=0, dir_x=-71, dir_y=-71,
            lanes_to_target=1, lanes_from_target=1, tl_dir=1, tl_behavior=1,
        )

        links = [
            (0, 1),  # 0: v0 -> v1 (navi 0)
            (0, 2),  # 1: v0 -> v2 (navi 2)
            (0, 0),  # 2: v1 -> v0 (navi 0)
            (0, 2),  # 3: v1 -> v2 (navi 1)
            (0, 1),  # 4: v2 -> v1 (navi 1)
            (0, 0),  # 5: v2 -> v0 (navi 2)
            (0, 11), # 6: p0 -> p1
            (0, 10), # 7: p1 -> p0
        ]
        navi_links = [
            (0, 0),
            (0, 2),
            (0, 0),
            (0, 1),
            (0, 1),
            (0, 2),
            (0, 0),
            (0, 0),
        ]

        blob = _build_full_nodes_dat(
            [v0, v1, v2], [p0, p1], [navi0_v0_v1, navi1_v1_v2, navi2_v2_v0], links, navi_links
        )
        img_bytes = _build_img_v2([("nodes0.dat", blob)])

        with tempfile.TemporaryDirectory() as tmpdir:
            img_path = Path(tmpdir) / "gta3.img"
            out_path = Path(tmpdir) / "nav_graph.dat"
            img_path.write_bytes(img_bytes)

            stats = extract_nodes.extract_from_img(img_path, out_path)
            self.assertEqual(stats["vehicle_nodes"], 3)
            self.assertEqual(stats["ped_nodes"], 2)
            self.assertEqual(stats["vehicle_sinks"], 0)
            self.assertEqual(stats["vehicle_largest_scc"], 3)

            veh_edges: dict[int, list[str]] = {}
            ped_edges: dict[int, list[str]] = {}
            for line in out_path.read_text(encoding="utf-8").splitlines()[1:]:
                parts = line.split(",")
                kind = parts[0]
                nid = int(parts[1])
                tokens = [tok for tok in parts[8].split(";") if tok]
                if kind == "V":
                    veh_edges[nid] = tokens
                else:
                    ped_edges[nid] = tokens

            self.assertEqual(veh_edges[0], ["1:2:1:1", "2:1:0:0"])
            self.assertEqual(veh_edges[1], ["2:3:1:2"])
            self.assertEqual(veh_edges[2], ["0:1:0:1"])
            self.assertEqual(ped_edges[10], ["11"])
            self.assertEqual(ped_edges[11], ["10"])

    def test_cnavinode_dead_end_anti_sink_adds_return_edge_when_link_count_is_1(self) -> None:
        # V0 (link_count=1) -> V1 (link_count=1, beco sem saida com CNaviNode apontando V0->V1 mao unica)
        # O pos-processamento anti-sumidouro deve adicionar a meia-volta V1 -> V0 (0:1:0:0).
        v0 = _pack_path_node(
            0.0, 0.0, 10.0, link_id=0, area_id=0, node_id=0, path_width=16, link_count=1
        )
        v1 = _pack_path_node(
            0.0, 40.0, 10.0, link_id=1, area_id=0, node_id=1, path_width=16, link_count=1
        )
        navi0 = _pack_navi_node(
            0.0, 20.0, target_area=0, target_node=1, dir_x=0, dir_y=100,
            lanes_to_target=1, lanes_from_target=0, tl_dir=0, tl_behavior=0,
        )
        blob = _build_full_nodes_dat(
            [v0, v1], [], [navi0], [(0, 1), (0, 0)], [(0, 0), (0, 0)]
        )
        img_bytes = _build_img_v2([("nodes0.dat", blob)])

        with tempfile.TemporaryDirectory() as tmpdir:
            img_path = Path(tmpdir) / "gta3.img"
            out_path = Path(tmpdir) / "nav_graph.dat"
            img_path.write_bytes(img_bytes)

            stats = extract_nodes.extract_from_img(img_path, out_path)
            self.assertEqual(stats["vehicle_sinks"], 0)

            veh_edges: dict[int, list[str]] = {}
            for line in out_path.read_text(encoding="utf-8").splitlines()[1:]:
                parts = line.split(",")
                veh_edges[int(parts[1])] = [tok for tok in parts[8].split(";") if tok]

            self.assertEqual(veh_edges[0], ["1:1:1:0"])
            self.assertEqual(veh_edges[1], ["0:1:0:0"])

    def test_cnavinode_clamps_tl_behavior_3_to_0(self) -> None:
        # CNaviNode com tl_behavior=3 (bits 16..17 = 0b11) deve ser clamped para 0
        # tanto no sentido O->T (tl_dir=1) quanto T->O (tl_dir=0).
        v0 = _pack_path_node(
            0.0, 0.0, 10.0, link_id=0, area_id=0, node_id=0, path_width=16, link_count=1
        )
        v1 = _pack_path_node(
            0.0, 50.0, 10.0, link_id=1, area_id=0, node_id=1, path_width=16, link_count=1
        )
        v2 = _pack_path_node(
            50.0, 50.0, 10.0, link_id=2, area_id=0, node_id=2, path_width=16, link_count=1
        )
        navi0 = _pack_navi_node(
            0.0, 25.0, target_area=0, target_node=1, dir_x=0, dir_y=100,
            lanes_to_target=1, lanes_from_target=1, tl_dir=1, tl_behavior=3,
        )
        navi1 = _pack_navi_node(
            25.0, 50.0, target_area=0, target_node=1, dir_x=-100, dir_y=0,
            lanes_to_target=1, lanes_from_target=1, tl_dir=0, tl_behavior=3,
        )
        blob = _build_full_nodes_dat(
            [v0, v1, v2],
            [],
            [navi0, navi1],
            [(0, 1), (0, 2), (0, 1)],
            [(0, 0), (0, 1), (0, 1)],
        )
        img_bytes = _build_img_v2([("nodes0.dat", blob)])

        with tempfile.TemporaryDirectory() as tmpdir:
            img_path = Path(tmpdir) / "gta3.img"
            out_path = Path(tmpdir) / "nav_graph.dat"
            img_path.write_bytes(img_bytes)

            extract_nodes.extract_from_img(img_path, out_path)

            veh_edges: dict[int, list[str]] = {}
            for line in out_path.read_text(encoding="utf-8").splitlines()[1:]:
                parts = line.split(",")
                veh_edges[int(parts[1])] = [tok for tok in parts[8].split(";") if tok]

            self.assertEqual(veh_edges[0], ["1:1:0:0"])
            self.assertTrue(veh_edges[0][0].endswith(":0"))
            self.assertFalse(veh_edges[0][0].endswith(":3"))
            self.assertIn("2:1:0:0", veh_edges[1])
            self.assertFalse(any(tok.endswith(":3") for tok in veh_edges[1]))


if __name__ == "__main__":
    unittest.main()
