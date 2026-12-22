# usage: prune-forge-out.py <out dir> <forge cache file>
# Deletes every file of <out dir> that the forge cache file does not reference.
# forge keeps the artifact of a source file that was deleted or renamed, but drops it from its cache file.
# Tests never see it (forge only loads the artifacts its cache lists), but anything that reads out/ from disk
# (the storage layout test) would, and a restored build cache would carry it forward forever.
import json, os, sys

out, cache_file = sys.argv[1], sys.argv[2]
with open(cache_file) as f:
    cache = json.load(f)
keep = set()
for entry in cache["files"].values():
    for versions in entry.get("artifacts", {}).values():
        for profiles in versions.values():
            for artifact in profiles.values():
                keep.add(os.path.normpath(os.path.join(out, artifact["path"])))
builds = cache.get("builds", [])
for build_id in builds:
    keep.add(os.path.normpath(os.path.join(out, "build-info", build_id + ".json")))

removed = 0
for root, dirs, files in os.walk(out):
    for name in files:
        path = os.path.normpath(os.path.join(root, name))
        if path not in keep:
            os.remove(path)
            removed += 1
for root, dirs, files in os.walk(out, topdown=False):
    if root != out and not os.listdir(root):
        os.rmdir(root)
print(f"{out}: kept {len(keep)} files, removed {removed} stale ones")
