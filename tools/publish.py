#!/usr/bin/env python3
"""Package an addon folder and record it in manifest.json.

Usage:
  python3 tools/publish.py <addon folder> --id Codex --name Codex --clients forever \
      [--remove HordeCodex] [--note "What changed"] [--note "Another line"]

The version comes from the addon's .toc "## Version:" line. The zip lands in
addons/<id>/<id>-<version>.zip with the addon folder at the top level, which is
what the Windows Addon Updater expects. Then commit and push the repository.
"""
import argparse, datetime, json, os, re, sys, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MANIFEST = os.path.join(ROOT, "manifest.json")


def toc_version(folder):
    name = os.path.basename(os.path.normpath(folder))
    toc = os.path.join(folder, name + ".toc")
    with open(toc, encoding="utf-8", errors="replace") as f:
        for line in f:
            m = re.match(r"^##\s*Version:\s*(.+?)\s*$", line)
            if m:
                return m.group(1)
    sys.exit(f"No '## Version:' line in {toc}")


def make_zip(folder, out):
    name = os.path.basename(os.path.normpath(folder))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for dirpath, dirs, files in os.walk(folder):
            dirs.sort()
            for fn in sorted(files):
                full = os.path.join(dirpath, fn)
                arc = os.path.join(name, os.path.relpath(full, folder)).replace(os.sep, "/")
                info = zipfile.ZipInfo(arc, date_time=(2026, 1, 1, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                with open(full, "rb") as fh:
                    z.writestr(info, fh.read())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("folder")
    ap.add_argument("--id", required=True)
    ap.add_argument("--name", required=True)
    ap.add_argument("--clients", required=True, help="comma list: forever,retail")
    ap.add_argument("--remove", action="append", default=[], help="old folder to delete on install")
    ap.add_argument("--note", action="append", default=[])
    ap.add_argument("--keep-old", action="store_true", help="keep older zips for this addon")
    a = ap.parse_args()

    ver = toc_version(a.folder)
    folder_name = os.path.basename(os.path.normpath(a.folder))
    rel = f"addons/{a.id}/{a.id}-{ver}.zip"
    out = os.path.join(ROOT, rel)
    if not a.keep_old and os.path.isdir(os.path.dirname(out)):
        for old in os.listdir(os.path.dirname(out)):
            if old.endswith(".zip") and old != os.path.basename(out):
                os.remove(os.path.join(os.path.dirname(out), old))
    make_zip(a.folder, out)

    with open(MANIFEST, encoding="utf-8") as f:
        man = json.load(f)
    entry = {
        "id": a.id,
        "name": a.name,
        "version": ver,
        "date": datetime.date.today().isoformat(),
        "clients": [c.strip() for c in a.clients.split(",") if c.strip()],
        "folders": [folder_name],
        "remove": a.remove,
        "zip": rel,
        "notes": a.note,
    }
    addons = [x for x in man["addons"] if x["id"] != a.id]
    order = [x["id"] for x in man["addons"]]
    addons.append(entry)
    addons.sort(key=lambda x: order.index(x["id"]) if x["id"] in order else 99)
    man["addons"] = addons
    man["updated"] = datetime.datetime.now().isoformat(timespec="seconds")
    with open(MANIFEST, "w", encoding="utf-8") as f:
        json.dump(man, f, indent=2)
        f.write("\n")
    print(f"Published {a.name} {ver} -> {rel}")


if __name__ == "__main__":
    main()
