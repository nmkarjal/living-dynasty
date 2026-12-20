"""Does the mod find its own folder, however it is installed and started? Run: python -I tools/test_core.py"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__))).replace("\\", "/")
sys.path.insert(0, os.path.join(ROOT, "tools"))
from mini_lua import LuaTable, Return, Scope, compile_lua, library  # noqa: E402

with open(ROOT + "/mods/LivingVillage/Scripts/core.lua", encoding="utf-8") as file:
    text = file.read()
PART = text[text.index("local function findFolder()"):text.index("---------------------------------------------------------------- log and errors")]
FOLDER = "D:/Games/Win64/ue4ss/Mods/LivingVillage/"
failures = 0


def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"   {detail}"))


def find(source="", path="", there=(FOLDER,), own=None):
    said = []
    scope = library()
    scope.vars.update(debug=LuaTable(getinfo=lambda level, what: [LuaTable(source=source)]), package=LuaTable(path=path), LIVING_VILLAGE_FOLDER=own, Core=LuaTable(), print=lambda t: said.append(t) or [],
                      io=LuaTable(open=lambda name, mode="r": [LuaTable(close=lambda s: []) if name in {f + "config.txt" for f in there} else None]))
    try:
        compile_lua(PART + "\nreturn Core.folder")(Scope(scope))
    except Return as result:
        return result.values[0], said


windows = FOLDER.replace("/", "\\")
check("from the path of its own file", find("@" + windows + "Scripts\\core.lua")[0] == FOLDER, find("@" + windows + "Scripts\\core.lua"))
check("from where Lua looks for files", find("=core", "C:\\x\\?.lua;" + windows + "Scripts\\?.lua;C:\\y\\?.lua")[0] == FOLDER, find("=core", "C:\\x\\?.lua;" + windows + "Scripts\\?.lua;C:\\y\\?.lua"))
check("in the usual place next to the game", find(there=("ue4ss/Mods/LivingVillage/",))[0] == "ue4ss/Mods/LivingVillage/")
check("in the place of older UE4SS versions", find(there=("Mods/LivingVillage/",))[0] == "Mods/LivingVillage/")
check("a folder without our settings is not ours", find("@C:\\other\\Scripts\\core.lua", there=("Mods/LivingVillage/",))[0] == "Mods/LivingVillage/")
check("nowhere: it says so instead of failing", find(there=())[0] == "" and len(find(there=())[1]) == 1, find(there=()))
sys.exit(failures > 0)
