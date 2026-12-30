"""Build the offline city index from an unmodified GeoNames cities1000.zip.

Download https://download.geonames.org/export/dump/cities1000.zip outside the
checkout. Run python3 Scripts/generate_nearby_cities.py /path/to/cities1000.zip
to verify this snapshot, or add --update to replace the index and its notice
together after reviewing a newer source. The upstream archive changes daily.
This is a developer tool. The app never downloads city data.
"""
import argparse
import hashlib
from pathlib import Path
import struct
import zipfile


ROOT = Path(__file__).resolve().parents[1] / 'Sources/Calc84/Resources'
PLACES = {'PPL', 'PPLC', 'PPLG', 'PPLA', 'PPLA2', 'PPLA3', 'PPLA4', 'PPLA5'}


def build(raw):
    # Latitude order lets the app search a small band without decoding a list.
    # Discard alternate names, IDs, elevation, time zones and other unused fields.
    points = {}
    for row in raw.decode('utf-8').splitlines():
        fields = row.split('\t')
        if len(fields) != 19:
            raise ValueError('Unexpected GeoNames schema')
        name, kind, country, state, population = fields[1], fields[7], fields[8], fields[10], int(fields[14])
        if fields[6] != 'P' or kind not in PLACES:
            continue
        if country != 'US' and population < 10_000 and kind not in {'PPLC', 'PPLA'}:
            continue
        if any(text in name.lower() for text in ('(historical)', 'duplicate of', '://', 'va medical center', 'va boston healthcare')):
            continue
        if not name.strip() or len(country) != 2 or not country.isascii() or not country.isalpha():
            raise ValueError('Invalid place name or country')
        if country == 'US':
            if len(state) != 2 or not state.isascii() or not state.isalpha():
                raise ValueError('Invalid state code')
            name += ', ' + state
        latitude, longitude = (round(float(value) * 100_000) for value in fields[4:6])
        if abs(latitude) > 9_000_000 or abs(longitude) > 18_000_000:
            raise ValueError('Invalid coordinates')
        # Prefer the most populous place when two names have identical centers.
        center = latitude, longitude
        entry = population, name.encode('utf-8'), country.encode('ascii')
        if center not in points or entry > points[center]:
            points[center] = entry

    table, labels = bytearray(), bytearray()
    for (lat, lon), (population, label, country) in sorted(points.items()):
        radius_km = 10 if population >= 100_000 else 6 if population >= 15_000 else 3
        table += struct.pack('<iiIBB2s', lat, lon, len(labels), len(label), radius_km, country)
        labels += label
    return struct.pack('<8sII', b'C84GEO01', len(points), len(labels)) + table + labels


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    parser.add_argument('--update', action='store_true', help='Replace the bundled snapshot and notice')
    args = parser.parse_args()
    with zipfile.ZipFile(args.archive) as source:
        info = source.getinfo('cities1000.txt')
        if info.file_size > 100_000_000:
            parser.error('Unexpected source size')
        raw = source.read(info)
        date = '%04d-%02d-%02d' % info.date_time[:3]
    index = build(raw)
    count = struct.unpack_from('<I', index, 8)[0]
    if not 40_000 <= count <= 100_000:
        parser.error('Unexpected number of places. Check the upstream data format.')
    notice = f"""Geographical data © GeoNames contributors
https://www.geonames.org/

The source data and this adapted place index are available under the
Creative Commons Attribution 4.0 International License (CC BY 4.0).
https://creativecommons.org/licenses/by/4.0/

Calc84 selected populated places, omitted unused fields, combined identical
coordinates, added US state abbreviations and assigned distance limits by
population. The resulting binary index includes {count:,} places. A nearby
place is an estimate based on a center point. Data is provided as is, without
warranty. GeoNames does not endorse Calc84.

GeoNames cities1000 data dated {date}
https://download.geonames.org/export/dump/cities1000.zip
SHA-256 of cities1000.txt
{hashlib.sha256(raw).hexdigest()}
""".encode('utf-8')
    for target, data in [(ROOT / 'NearbyCities.dat', index), (ROOT / 'ThirdParty/GeoNames.txt', notice)]:
        if args.update:
            target.write_bytes(data)
        elif not target.is_file() or target.read_bytes() != data:
            parser.error(f'{target.name} differs. Use the archived snapshot or review a new one before --update.')
    print(f'{count:,} places, {len(index):,} bytes, SHA-256 {hashlib.sha256(index).hexdigest()}')


if __name__ == '__main__':
    main()
