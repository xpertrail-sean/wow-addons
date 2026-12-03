# wow-addons

Home for Jerri-Lynn's World of Warcraft addons and the Windows **Addon Updater** that installs them.

| Addon | Games |
|---|---|
| Codex (her characters) | WoW Forever |
| Stat Rank | WoW Forever, Retail |
| Combo Compare | WoW Forever, Retail |

## How it works
- `manifest.json` lists the latest version of each addon and where its zip is.
- `addons/<id>/<id>-<version>.zip` holds each addon, with the addon folder at the top level.
- `updater/` holds the Windows tool. On her PC, keep `AddonUpdater.ps1` and `Addon Updater.cmd` together and open `Addon Updater.cmd` (or the desktop shortcut it makes). It compares the `## Version:` line in each installed `.toc` with the manifest and installs anything newer. It can also update itself when `updater.version` in the manifest goes up.

## Publishing an update
```
python3 tools/publish.py <path to addon folder> --id StatRank --name "Stat Rank" --clients forever,retail --note "What changed"
git add -A && git commit -m "Stat Rank 2.6" && git push
```
