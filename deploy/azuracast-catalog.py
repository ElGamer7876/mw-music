#!/usr/bin/env python3
"""Exporta los metadatos de las estaciones seleccionadas desde el AzuraCast local."""

import argparse
import collections
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path, PurePosixPath


def docker(*arguments, source=None):
    return subprocess.run(
        ["docker", *arguments],
        input=source,
        stdout=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        check=True,
    ).stdout


def station_rows(container, stations):
    if any(not re.fullmatch(r"[a-z0-9_-]{1,100}", slug) for slug in stations):
        raise ValueError("Un identificador de estación no es válido")
    selected = ", ".join("'" + slug + "'" for slug in stations)
    query = f"""
        SELECT JSON_OBJECT(
            'id', CAST(m.id AS CHAR),
            'station', s.short_name,
            'path', m.path,
            'title', COALESCE(NULLIF(TRIM(m.title), ''), SUBSTRING_INDEX(m.path, '/', -1)),
            'artist', NULLIF(TRIM(m.artist), ''),
            'seconds', m.length
        )
        FROM station AS s
        JOIN station_media AS m ON m.storage_location_id = s.media_storage_location_id
        WHERE s.short_name IN ({selected}) AND m.length >= 30
        ORDER BY s.short_name, m.artist, m.title, m.id;
    """
    command = (
        'export MYSQL_PWD="$MYSQL_PASSWORD"; '
        'exec mariadb --connect-timeout=5 --default-character-set=utf8mb4 --batch '
        '--raw --skip-column-names --host "$MYSQL_HOST" '
        '--user "$MYSQL_USER" --database "$MYSQL_DATABASE"'
    )
    output = docker("exec", "-i", container, "sh", "-ec", command, source=query)
    return [json.loads(line) for line in output.splitlines() if line]


def media_directories(container, stations):
    mounts = json.loads(docker("inspect", "--format", "{{json .Mounts}}", container))
    mount = next(
        (item for item in mounts if item["Destination"] == "/var/azuracast/stations"),
        None,
    )
    if not mount:
        raise ValueError("El contenedor carece del directorio de estaciones esperado")
    root = Path(mount["Source"]).resolve(strict=True)
    directories = {
        slug: (root / slug / "media").resolve(strict=True) for slug in stations
    }
    if any(not path.is_dir() or not path.is_relative_to(root) for path in directories.values()):
        raise ValueError("Una estación no tiene un directorio de medios dentro de AzuraCast")
    return directories


def export_catalog(destination, stations, container):
    directories = media_directories(container, stations)
    rows = station_rows(container, stations)
    counts = collections.Counter()
    missing = collections.Counter()
    catalog = []
    for row in rows:
        relative = PurePosixPath(row["path"])
        if relative.is_absolute() or ".." in relative.parts or relative.suffix.lower() != ".mp3":
            raise ValueError("AzuraCast devolvió una ruta de audio fuera del formato admitido")
        root = directories[row["station"]]
        source = (root / relative).resolve()
        if not source.is_relative_to(root):
            raise ValueError("Una ruta de audio sale del directorio de su estación")
        if not source.is_file():
            missing[row["station"]] += 1
            continue
        catalog.append(row)
        counts[row["station"]] += 1
    if any(not counts[station] for station in stations):
        raise ValueError("Una de las estaciones seleccionadas no tiene pistas MP3 disponibles")
    with tempfile.NamedTemporaryFile(
        dir=destination.parent, mode="w", encoding="utf-8", delete=False
    ) as temporary:
        temporary_path = Path(temporary.name)
        try:
            json.dump(catalog, temporary, ensure_ascii=False, separators=(",", ":"))
            temporary.close()
            os.replace(temporary_path, destination)
        finally:
            temporary_path.unlink(missing_ok=True)
    for station in stations:
        print(f"{station}: {counts[station]} pistas disponibles, {missing[station]} archivos ausentes")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("stations", nargs="+")
    parser.add_argument("--container", default="azuracast")
    args = parser.parse_args()
    export_catalog(args.destination, list(dict.fromkeys(args.stations)), args.container)


if __name__ == "__main__":
    main()
