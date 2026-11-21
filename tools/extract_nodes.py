"""Extrator do grafo de navegacao GTA:SA (IMG v2 -> nodes0..63.dat -> GTASANAV 1)."""

from __future__ import annotations

import argparse
import re
import struct
import sys
from dataclasses import dataclass, field
from pathlib import Path

SECTOR_SIZE = 2048
IMG_MAGIC = b"VER2"
NODES_FILENAME_RE = re.compile(r"^nodes([0-9]|[1-5][0-9]|6[0-3])\.dat$", re.IGNORECASE)
DEFAULT_OUTPUT_PATH = (
    Path(__file__).resolve().parents[1]
    / "resources"
    / "[gtasa-world]"
    / "gtasa_nav"
    / "assets"
    / "nav_graph.dat"
)
DEFAULT_GTA_DIR = Path(
    r"D:\JogosSTEAM\steamapps\common\Grand Theft Auto San Andreas"
)


@dataclass
class RawPathNode:
    """Representa um CPathNode de 28 bytes decodificado de nodes*.dat."""

    kind: str  # "V" ou "P"
    global_id: int
    area_id: int
    node_id: int
    x: float
    y: float
    z: float
    path_width: int
    flood_fill: int
    raw_flags: int
    link_id: int
    link_count: int
    speed_limit: int
    is_emergency: int
    lanes: int
    raw_targets: list[int] = field(default_factory=list)


def _estimate_lanes(path_width: int) -> int:
    if path_width <= 0:
        return 1
    if path_width <= 6:
        return max(1, int(path_width))
    return max(1, min(6, int(round(path_width / 16.0))))


def _derive_speed_limit(kind: str, raw_flags: int, path_width: int) -> int:
    """Deriva nivel de velocidade (1=urbana, 2=avenida/via rapida, 3=rodovia).

    No formato binario real do GTA:SA (CPathNode), os bits 14..15 sao 0 em 100% dos nos.
    Os bits 12..13 carregam os flags de rodovia (bit 12 = not_highway, bit 13 = highway/freeway).
    Nos terrestres V sempre recebem speed >= 1; nos de pedestre P sempre recebem 1.
    """
    if kind == "P":
        return 1
    highway_bits = (raw_flags >> 12) & 0x03
    if (highway_bits & 0x02) != 0:
        return 3
    if path_width >= 40:
        return 2
    return 1


def _decode_nodes_blob(blob: bytes) -> tuple[list[RawPathNode], list[RawPathNode]]:
    """Decodifica um arquivo binario nodes*.dat no formato real CPathNode do GTA:SA."""
    if len(blob) < 20:
        raise ValueError("Bloco nodes*.dat truncado (< 20 bytes de header)")

    total_nodes, veh_nodes, ped_nodes, navi_nodes, links_count = struct.unpack_from(
        "<5I", blob, 0
    )
    if veh_nodes + ped_nodes > total_nodes:
        raise ValueError(
            f"Header nodes*.dat inconsistente: veh({veh_nodes}) + ped({ped_nodes}) > total({total_nodes})"
        )

    nodes_bytes_len = total_nodes * 28
    navi_bytes_len = navi_nodes * 14
    links_bytes_len = links_count * 4
    min_required = 20 + nodes_bytes_len + navi_bytes_len + links_bytes_len
    if len(blob) < min_required:
        raise ValueError(
            f"Bloco nodes*.dat truncado: esperado >= {min_required} bytes, recebido {len(blob)}"
        )

    links_offset = 20 + nodes_bytes_len + navi_bytes_len
    links_table: list[int] = []
    for idx in range(links_count):
        target_area, target_node = struct.unpack_from(
            "<2H", blob, links_offset + idx * 4
        )
        target_global_id = ((target_area & 0xFFFF) << 16) | (target_node & 0xFFFF)
        links_table.append(target_global_id)

    veh_out: list[RawPathNode] = []
    ped_out: list[RawPathNode] = []

    for idx in range(total_nodes):
        offset = 20 + idx * 28
        (
            _mem_addr,
            _zero,
            x_raw,
            y_raw,
            z_raw,
            _heuristic,
            link_id,
            area_id,
            node_id,
            path_width,
            flood_fill,
            raw_flags,
        ) = struct.unpack_from("<2I3h4H2BI", blob, offset)

        # Byte +23 e flood_fill (componente conexo) - NUNCA descartar V ou P por flood_fill.
        # Bit 7 de flags e bWaterNode (barco/agua): filtrar APENAS em nos de veiculo (V).
        # Bit 8 de flags e bEmergencyVehiclesOnly.
        if idx < veh_nodes:
            is_boat = ((raw_flags >> 7) & 0x01) == 1
            if is_boat:
                continue

            link_count = raw_flags & 0x0F
            is_emergency = (raw_flags >> 8) & 0x01
            speed_limit = _derive_speed_limit("V", raw_flags, path_width)
            lanes = _estimate_lanes(path_width)
            global_id = ((area_id & 0xFFFF) << 16) | (node_id & 0xFFFF)
            targets = links_table[link_id : min(links_count, link_id + link_count)]

            veh_out.append(
                RawPathNode(
                    kind="V",
                    global_id=global_id,
                    area_id=area_id,
                    node_id=node_id,
                    x=x_raw / 8.0,
                    y=y_raw / 8.0,
                    z=z_raw / 8.0,
                    path_width=path_width,
                    flood_fill=flood_fill,
                    raw_flags=raw_flags,
                    link_id=link_id,
                    link_count=link_count,
                    speed_limit=speed_limit,
                    is_emergency=is_emergency,
                    lanes=lanes,
                    raw_targets=targets,
                )
            )
        elif idx < veh_nodes + ped_nodes:
            link_count = raw_flags & 0x0F
            is_emergency = (raw_flags >> 8) & 0x01
            speed_limit = _derive_speed_limit("P", raw_flags, path_width)
            lanes = _estimate_lanes(path_width)
            global_id = ((area_id & 0xFFFF) << 16) | (node_id & 0xFFFF)
            targets = links_table[link_id : min(links_count, link_id + link_count)]

            ped_out.append(
                RawPathNode(
                    kind="P",
                    global_id=global_id,
                    area_id=area_id,
                    node_id=node_id,
                    x=x_raw / 8.0,
                    y=y_raw / 8.0,
                    z=z_raw / 8.0,
                    path_width=path_width,
                    flood_fill=flood_fill,
                    raw_flags=raw_flags,
                    link_id=link_id,
                    link_count=link_count,
                    speed_limit=speed_limit,
                    is_emergency=is_emergency,
                    lanes=lanes,
                    raw_targets=targets,
                )
            )

    return veh_out, ped_out


def _resolve_and_deduplicate_neighbors(
    nodes_by_id: dict[int, RawPathNode]
) -> dict[int, list[int]]:
    """Filtra links para nos existentes do mesmo conjunto, garante simetria e remove auto-loops/duplicatas."""
    neighbors_map: dict[int, list[int]] = {nid: [] for nid in nodes_by_id}
    seen_map: dict[int, set[int]] = {nid: set() for nid in nodes_by_id}

    def _add_edge(src_id: int, dst_id: int) -> None:
        if src_id == dst_id:
            return
        if dst_id not in nodes_by_id:
            return
        if dst_id not in seen_map[src_id]:
            seen_map[src_id].add(dst_id)
            neighbors_map[src_id].append(dst_id)
        if src_id not in seen_map[dst_id]:
            seen_map[dst_id].add(src_id)
            neighbors_map[dst_id].append(src_id)

    for nid in sorted(nodes_by_id):
        node = nodes_by_id[nid]
        for target_id in node.raw_targets:
            _add_edge(nid, target_id)

    return neighbors_map


def extract_from_img(img_path: str | Path, out_path: str | Path) -> dict[str, int]:
    """Lê gta3.img (VER2) em modo somente leitura, extrai nodes0..63.dat e grava GTASANAV 1."""
    img_file = Path(img_path)
    out_file = Path(out_path)

    if not img_file.is_file():
        raise FileNotFoundError(f"Arquivo IMG nao encontrado: '{img_file}'")

    veh_by_id: dict[int, RawPathNode] = {}
    ped_by_id: dict[int, RawPathNode] = {}
    matched_files = 0

    file_size = img_file.stat().st_size

    with img_file.open("rb") as fh:
        header = fh.read(8)
        if len(header) < 8:
            raise ValueError(
                f"Arquivo IMG invalido ou truncado (esperado header 'VER2' de 8 bytes): '{img_file}'"
            )

        magic, entry_count = struct.unpack("<4sI", header)
        if magic != IMG_MAGIC:
            raise ValueError(
                f"Formato IMG invalido em '{img_file}': esperado magic b'VER2', encontrado {magic!r}"
            )

        dir_size = entry_count * 32
        if 8 + dir_size > file_size:
            raise ValueError(
                f"Diretorio IMG v2 truncado ou corrompido em '{img_file}': "
                f"entry_count={entry_count} exige {8 + dir_size} bytes, arquivo tem {file_size} bytes"
            )

        dir_data = fh.read(dir_size)
        if len(dir_data) < dir_size:
            raise ValueError(
                f"Diretorio IMG v2 truncado em '{img_file}': esperado {entry_count} entradas"
            )

        node_entries: list[tuple[int, int, int, str]] = []
        for idx in range(entry_count):
            offset_sectors, streaming_size, size_in_archive, raw_name = (
                struct.unpack_from("<IHH24s", dir_data, idx * 32)
            )
            name = (
                raw_name.split(b"\x00", 1)[0]
                .decode("ascii", errors="ignore")
                .strip()
            )
            sectors = streaming_size if streaming_size > 0 else size_in_archive
            entry_offset_bytes = offset_sectors * SECTOR_SIZE
            entry_size_bytes = sectors * SECTOR_SIZE
            if entry_offset_bytes + entry_size_bytes > file_size:
                raise ValueError(
                    f"Entrada IMG v2 fora dos limites do arquivo em '{img_file}': "
                    f"'{name}' (offset={entry_offset_bytes}, size={entry_size_bytes}) "
                    f"excede {file_size} bytes"
                )
            m = NODES_FILENAME_RE.match(name)
            if not m:
                continue
            area_num = int(m.group(1))
            node_entries.append((area_num, offset_sectors, sectors, name))

        node_entries.sort(key=lambda item: item[0])

        for _area_num, offset_sectors, sectors, _name in node_entries:
            if sectors <= 0:
                continue
            expected_bytes = sectors * SECTOR_SIZE
            fh.seek(offset_sectors * SECTOR_SIZE)
            blob = fh.read(expected_bytes)
            if len(blob) < expected_bytes:
                raise ValueError(
                    f"Bloco IMG v2 truncado para '{_name}' em '{img_file}': "
                    f"esperado {expected_bytes} bytes, recebido {len(blob)}"
                )
            veh_list, ped_list = _decode_nodes_blob(blob)
            matched_files += 1
            for vnode in veh_list:
                veh_by_id[vnode.global_id] = vnode
            for pnode in ped_list:
                ped_by_id[pnode.global_id] = pnode

    veh_neighbors = _resolve_and_deduplicate_neighbors(veh_by_id)
    ped_neighbors = _resolve_and_deduplicate_neighbors(ped_by_id)

    out_file.parent.mkdir(parents=True, exist_ok=True)
    lines: list[str] = ["GTASANAV 1"]

    for nid in sorted(veh_by_id):
        n = veh_by_id[nid]
        nbr_str = ";".join(str(x) for x in veh_neighbors[nid])
        lines.append(
            f"V,{n.global_id},{n.x:.2f},{n.y:.2f},{n.z:.2f},{n.lanes},{n.speed_limit},{n.is_emergency},{nbr_str}"
        )

    for nid in sorted(ped_by_id):
        n = ped_by_id[nid]
        nbr_str = ";".join(str(x) for x in ped_neighbors[nid])
        lines.append(
            f"P,{n.global_id},{n.x:.2f},{n.y:.2f},{n.z:.2f},{n.lanes},{n.speed_limit},{n.is_emergency},{nbr_str}"
        )

    out_file.write_text("\n".join(lines) + "\n", encoding="utf-8")

    return {
        "files_extracted": matched_files,
        "vehicle_nodes": len(veh_by_id),
        "ped_nodes": len(ped_by_id),
    }


def _resolve_img_path(gta_dir: str | None, img_path: str | None) -> Path:
    if img_path:
        return Path(img_path)
    base_dir = Path(gta_dir) if gta_dir else DEFAULT_GTA_DIR
    candidate = base_dir / "models" / "gta3.img"
    if candidate.is_file():
        return candidate
    if base_dir.is_dir():
        for sub in base_dir.iterdir():
            if sub.is_dir() and sub.name.lower() == "models":
                for child in sub.iterdir():
                    if child.is_file() and child.name.lower() == "gta3.img":
                        return child
    return candidate


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Extrai nodes0..63.dat do models/gta3.img (IMG v2) para GTASANAV 1."
    )
    parser.add_argument(
        "--gta-dir",
        default=None,
        help="Diretorio raiz do GTA: San Andreas contendo models/gta3.img",
    )
    parser.add_argument(
        "--img",
        default=None,
        help="Caminho direto para gta3.img (opcional; sobrescreve --gta-dir)",
    )
    parser.add_argument(
        "--output",
        default=str(DEFAULT_OUTPUT_PATH),
        help="Caminho de saida do arquivo nav_graph.dat",
    )
    args = parser.parse_args(argv)

    try:
        resolved_img = _resolve_img_path(args.gta_dir, args.img)
        stats = extract_from_img(resolved_img, args.output)
    except (FileNotFoundError, ValueError, OSError) as exc:
        print(f"ERRO: {exc}", file=sys.stderr)
        return 1

    print(
        f"extract_nodes.py: OK ({stats['files_extracted']} arquivos nodes*.dat, "
        f"{stats['vehicle_nodes']} nos V, {stats['ped_nodes']} nos P -> '{args.output}')"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
