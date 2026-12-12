"""An export's settings are registry.json's (mpv/scripts/workspace/registry.json, docs/design/export-settings.md): the player's
exportsettings.lua, the Library's Share dialog (share.js) and its render recipe (renders.rs) read them there
(tests/registry_test.py checks each does). What's still apart, checked here:
  * gyroflow-export takes each size (--resolution) and encoding (--encode): its own argument parser
  * each setting's flag is gyroflow-export's on its command line, and stands for a key of the settings JSON
    (registry.json settings_json) that exportsettings.lua's apply sets and gyroflow-export's apply_settings reads
  * each setting's default (its "default", else its first choice) is the player's options' (gyroflow.conf's export_size, …)
A choice added to the registry that the export doesn't take would fail the render. From the repository's folder:
python3 tests/export_choices_test.py"""
import json
import re

from twins import Checks, files, read

c = Checks("export choices")

reg = json.loads(read("mpv/scripts/workspace/registry.json"))["export"]
lua = read("mpv/scripts/gyroflow/exportsettings.lua")
# gyroflow-export, all its parts (src/bin/gyroflow-export/: options.rs parses, encode.rs sizes)
export = "\n".join(read(f) for f in files("vs-gyroflow/src/bin/gyroflow-export", [".rs"]))
plugin = read("mpv/scripts/gyroflow/main.lua")
settings = {s["key"]: s for s in reg["settings"]}
c.expect("the registry's export settings", set(settings) == {"size", "encode", "quality", "denoise", "radius", "edges", "chromatic"}, str(sorted(settings)))
# Custom's parts: taken with Custom only (the quality's first choice, "displayed"); their first value is as it plays
c.expect("Custom is the quality's first choice (what was rendered before)", settings["quality"]["choices"][0]["value"] == "displayed")
c.expect("Balanced is where the quality starts", settings["quality"].get("default") == "balanced")
c.expect("a default is one of its choices", all(s.get("default", s["choices"][0]["value"]) in [ch["value"] for ch in s["choices"]] for s in settings.values()))
c.expect("Custom's parts are marked", {k for k, s in settings.items() if s.get("custom")} == {"size", "encode", "denoise", "radius", "edges", "chromatic"})
c.expect("the Library's recipe leaves Custom's parts out with another quality", "export_custom(key)" in read("library/src/renders.rs"))
c.expect("the Library's Share shows them with Custom only", "EXPORT_CUSTOM" in read("library/ui/share.js"))
c.expect("each kind's settings are the registry's", all(set(v) <= set(settings) for v in reg["kinds"].values()), str(reg["kinds"]))

# gyroflow-export takes them
for ch in settings["size"]["choices"]:
    v = ch["value"]
    ok = v == "original" or (v.isdigit() and int(v) >= 16)
    c.expect(f"gyroflow-export --resolution {v}", ok and re.search(r'"original" \| ""', export))
encodes = set(re.findall(r'"(\w+)" => (?:false|true)', re.search(r'"--encode" => [^\n]*', export).group(0)))
for ch in settings["encode"]["choices"]:
    c.expect(f"gyroflow-export --encode {ch['value']}", ch["value"] in encodes, str(encodes))
json_keys = json.loads(read("mpv/scripts/workspace/registry.json"))["settings_json"]
for s in reg["settings"]:
    if s.get("flag"):
        field = next((k["key"] for k in json_keys if s["flag"] in k.get("cli", [])), None)
        c.expect(f"{s['key']}: {s['flag']} stands for a key of the settings JSON", field)
        c.expect(f"{s['key']}: exportsettings.lua sets st.{field}", re.search(rf"\bst\.{field}\b", lua))
        c.expect(f"{s['key']}: gyroflow-export reads {s['flag']}", f'"{s["flag"]}" =>' in export)
        c.expect(f"{s['key']}: gyroflow-export's apply_settings reads {field}", f'"{field}" =>' in export)

# The player's options start at each setting's default (its "default", else the first choice)
for kind, keys in reg["kinds"].items():
    prefix = "export" if kind == "video" else "photo"
    for k in keys:
        m = re.search(rf'\b{prefix}_{k} = "([^"]*)"', plugin)
        start = settings[k].get("default", settings[k]["choices"][0]["value"])
        c.expect(f"gyroflow/main.lua's {prefix}_{k} starts at {start}", m and m.group(1) == start,
                 m and m.group(1))
c.done()
