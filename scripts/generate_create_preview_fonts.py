"""Build licensed native Create preview font faces from pinned Google Fonts sources."""

import argparse
import hashlib
from io import BytesIO
import json
from pathlib import Path
from urllib.parse import quote
from urllib.request import urlopen

import fontTools
from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont


ROOT = Path(__file__).resolve().parents[1]
RESOURCES = Path("app/shared/src/commonMain/composeResources")
WEIGHTS = {400: "Regular", 500: "Medium", 600: "SemiBold", 700: "Bold"}
MAX_INPUT_BYTES = 16 * 1024 * 1024
# Standard Google Fonts Latin range, including the Latin-1 block and shared punctuation.
LATIN = (
    "U+0000-00FF,U+0131,U+0152-0153,U+02BB-02BC,U+02C6,U+02DA,U+02DC,U+0304,U+0308,"
    "U+0329,U+2000-206F,U+2074,U+20AC,U+2122,U+2191,U+2193,U+2212,U+2215,U+FEFF,U+FFFD"
)


def source_data(local_sources, revision, path, expected):
    if local_sources is None:
        url = f"https://raw.githubusercontent.com/google/fonts/{revision}/{quote(path, safe='/')}"
        with urlopen(url, timeout=30) as response:
            data = response.read(MAX_INPUT_BYTES + 1)
    else:
        with (local_sources / path).open("rb") as source:
            data = source.read(MAX_INPUT_BYTES + 1)
    if len(data) > MAX_INPUT_BYTES:
        raise ValueError(f"Source exceeds the size limit for {path}")
    if hashlib.sha256(data).hexdigest() != expected:
        raise ValueError(f"Source hash mismatch for {path}")
    return data


def write_notice(path, data):
    # Preserve notice text and normalize its transport whitespace.
    lines = data.decode("utf-8").splitlines()
    path.write_text("\n".join(line.rstrip() for line in lines).rstrip() + "\n", encoding="utf-8")


def create_face(data, family_number, weight):
    font = TTFont(BytesIO(data), recalcTimestamp=False)
    if "fvar" in font:
        axes = {axis.axisTag: axis.defaultValue for axis in font["fvar"].axes}
        axes["wght"] = weight
        instantiateVariableFont(font, axes, inplace=True)

    # The OFL prohibits some sources' Reserved Font Names in modified faces.
    # These identifiers describe our static derivatives, while the UI credits the originals.
    family = f"CF Preview {family_number:02d}"
    regular = weight == 400
    bold = weight == 700
    style = WEIGHTS[weight]
    legacy_family = family if regular or bold else f"{family} {style}"
    legacy_style = "Bold" if bold else "Regular"
    postscript = f"CFPreview{family_number:02d}-{style}"
    name_values = {
        1: legacy_family,
        2: legacy_style,
        3: postscript,
        4: f"{family} {style}",
        6: postscript,
        16: family,
        17: style,
        18: f"{family} {style}",
        21: family,
        22: style,
    }
    names = font["name"]
    for record in list(names.names):
        if record.nameID in name_values or record.nameID in (20, 25):
            names.removeNames(record.nameID, record.platformID, record.platEncID, record.langID)
    for name_id, value in name_values.items():
        names.setName(value, name_id, 3, 1, 0x409)
        names.setName(value, name_id, 1, 0, 0)
    note = names.getDebugName(10)
    derivative = "Modified by Compose Foundation to freeze axes and retain the Latin subset."
    names.setName(f"{note}\n{derivative}" if note else derivative, 10, 3, 1, 0x409)
    font["OS/2"].fsSelection = (font["OS/2"].fsSelection & ~0x60) | (0x40 if regular else 0x20 if bold else 0)
    font["OS/2"].usWeightClass = weight
    font["head"].macStyle = (font["head"].macStyle & ~0x1) | int(bold)
    if "STAT" in font:
        del font["STAT"]

    options = subset.Options()
    options.name_IDs = ["*"]
    options.drop_tables += ["FFTM", "meta"]
    # Include decomposed Latin text, typographic punctuation, ligatures and kerning.
    options.layout_features = ["*"]
    subsetter = subset.Subsetter(options=options)
    subsetter.populate(unicodes=subset.parse_unicodes(LATIN))
    subsetter.subset(font)
    return font


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="Read these pinned inputs from an existing mirror.")
    parser.add_argument("--output", type=Path, default=ROOT / RESOURCES, help="Compose resource directory.")
    args = parser.parse_args()
    manifest = json.loads(Path(__file__).with_name("create_preview_fonts.json").read_text(encoding="utf-8"))
    if fontTools.__version__ != manifest["fontToolsVersion"]:
        parser.error(f"Install fonttools=={manifest['fontToolsVersion']} to reproduce the exact output.")
    revision = manifest["googleFontsRevision"]
    fonts = args.output / "font"
    fonts.mkdir(parents=True, exist_ok=True)
    notices = args.output / "files/licenses/create-preview"
    notices.mkdir(parents=True, exist_ok=True)
    bytes_total = 0
    face_count = 0
    for family_number, entry in enumerate(manifest["families"], start=1):
        name = entry["id"]
        data = source_data(args.source, revision, entry["source"], entry["sourceSha256"])
        notice_name = "license" if "copyright" in entry else "OFL"
        license_data = source_data(args.source, revision, entry["license"], entry["licenseSha256"])
        write_notice(notices / f"{name}-{notice_name}.txt", license_data)
        if "copyright" in entry:
            copyright_data = source_data(args.source, revision, entry["copyright"], entry["copyrightSha256"])
            write_notice(notices / f"{name}-copyright.txt", copyright_data)
        weights = (400,) if name == "instrument-serif" else WEIGHTS
        for weight in weights:
            file = fonts / f"create_{name.replace('-', '_')}_{weight}.ttf"
            create_face(data, family_number, weight).save(file)
            bytes_total += file.stat().st_size
            face_count += 1
    print(f"{face_count} native faces, {bytes_total} bytes")


if __name__ == "__main__":
    main()
